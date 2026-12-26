///|
async fn[T] failure(run : async () -> T) -> @io.IoFailure {
  try run() catch {
    @io.IoError::Io(f) => f
    e => raise e
  } noraise {
    _ => fail("expected an I/O error")
  }
}

///|
/// Return distinct prefixes through the scratch path, possibly after EINTR.
priv struct PacketReader {
  packets : Array[Bytes]
  mut calls : Int32
  mut interrupt : Bool
}

///|
impl @async_io.AsyncRead for PacketReader with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  self.calls += 1
  if self.interrupt {
    self.interrupt = false
    raise @io.io_error(Interrupted, "read")
  }
  @async.pause()
  if self.packets.is_empty() {
    return 0
  }
  let packet = self.packets.remove(0)
  if packet.length() > max_len {
    return packet.length()
  }
  dst.blit_from_bytes(offset, packet, 0, packet.length())
  packet.length()
}

///|
/// Every other poll must suspend. Fail on a specified committed offset.
priv struct SlowWriter {
  out : Array[Byte]
  mut pending : Bool
  mut flushes : Int32
  stop : Int32
  fault : @io.IoErrorKind
}

///|
fn SlowWriter::new(
  stop~ : Int32 = -1,
  fault~ : @io.IoErrorKind = StorageFull,
) -> SlowWriter {
  { out: [], pending: false, flushes: 0, stop, fault, }
}

///|
fn SlowWriter::accept(
  self : SlowWriter,
  src : Bytes,
  offset : Int32,
  len : Int32,
) -> Int32 raise @io.IoError {
  if self.out.length() == self.stop {
    match self.fault {
      WriteZero => return 0
      ContractViolation => return len + 1
      kind => raise @io.io_error(kind, "sink")
    }
  }
  self.out.push(src[offset])
  1
}

///|
impl @async_io.AsyncWrite for SlowWriter with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  self.pending = !self.pending
  if self.pending {
    None
  } else {
    Some(self.accept(src, offset, len))
  }
}

///|
impl @async_io.AsyncWrite for SlowWriter with fn write(self, src, offset~, len~) {
  let n = self.accept(src, offset, len)
  @async.pause()
  n
}

///|
impl @async_io.AsyncWrite for SlowWriter with fn flush(self) {
  self.flushes += 1
  if self.stop == self.out.length() {
    raise @io.io_error(self.fault, "flush")
  }
}

///|
async test "shared prefix, pending packets, interrupted read and short writes use one progress counter" {
  let tail : PacketReader = {
    packets: [b"ef", b"ghi"],
    calls: 0,
    interrupt: true,
  }
  let r = @async_io.AsyncChain::new(
    @async_io.AsyncMemoryReader::new(b"_abcd_"[1:5]),
    tail,
  )
  let w = SlowWriter::new()
  let events = []
  let n = @async_io.copy(r, w, buffer_size=3, on_progress=p => {
    events.push(p.bytes_copied)
  })
  assert_eq(n, 9L)
  assert_eq(events, [3L, 4L, 6L, 9L])
  assert_eq(Bytes::from_array(w.out), b"abcdefghi")
  assert_eq(w.flushes, 1)
  assert_eq(tail.calls, 4)
  let (head, rest) = r.into_parts()
  assert_eq(@async_io.AsyncSeek::stream_position(head), 4L)
  assert_true(physical_equal(rest, tail))
}

///|
async test "copy reports only output accepted before the failing operation" {
  for kind in [@io.WriteZero, ContractViolation, StorageFull] {
    let w = SlowWriter::new(stop=5, fault=kind)
    let src = @async_io.AsyncMemoryReader::new(b"abcdefghi")
    let err = failure(() => @async_io.copy(src, w, buffer_size=3))
    assert_eq((err.kind, err.progress), (kind, 5L))
    assert_eq(Bytes::from_array(w.out), b"abcde")
    assert_eq(w.flushes, 0)
  }
  let w = SlowWriter::new(stop=3)
  let err = failure(() => {
    @async_io.copy(@async_io.AsyncMemoryReader::new(b"foo"), w)
  })
  assert_eq((err.operation, err.progress), ("flush", 3L))
  let invalid : PacketReader = {
    packets: [b"x", b"0123"],
    calls: 0,
    interrupt: false,
  }
  let out = @async_io.AsyncMemoryWriter::new()
  let err = failure(() => @async_io.copy(invalid, out, buffer_size=2))
  assert_eq((err.kind, err.progress), (ContractViolation, 1L))
  assert_eq(out.to_bytes(), b"x")
  assert_eq(
    failure(() => @async_io.copy(invalid, out, buffer_size=0)).kind,
    InvalidInput,
  )
}

///|
async test "short exact input and shared output keep offsets and report progress" {
  let src : PacketReader = {
    packets: [b"hi", b"!"],
    calls: 0,
    interrupt: true,
  }
  let dst = FixedArray::make(6, b'.')
  let err = failure(() => {
    @async_io.AsyncRead::read_exact(src, dst, offset=1, len=4)
  })
  assert_eq((err.kind, err.progress), (UnexpectedEof, 3L))
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b".hi!..")
  let w = SlowWriter::new(stop=3)
  let input = @buffer.SharedBytes::from_bytes(b"_12345_"[1:6])
  assert_eq(@async_io.write_shared(w, input, len=1), 1)
  let err = failure(() => @async_io.write_all_shared(w, input, offset=1))
  assert_eq((err.kind, err.progress), (StorageFull, 2L))
  assert_eq(Bytes::from_array(w.out), b"123")
  assert_eq(
    failure(() => @async_io.write_shared(w, input, offset=2, len=0x7fffffff)).kind,
    InvalidInput,
  )
  assert_eq(@async_io.write_shared(w, input, offset=5), 0)
  assert_eq(
    failure(() => @async_io.AsyncRead::read_exact(src, dst, offset=-1)).kind,
    InvalidInput,
  )
}

///|
async test "subranges joined across chain and take retain the original immutable backing" {
  let input = b".0123456789."
  let a = @async_io.AsyncMemoryReader::new(input[1:4])
  let b = @async_io.AsyncMemoryReader::new(input[4:11])
  let chain = @async_io.AsyncChain::new(a, b)
  let take = @async_io.AsyncTake::new(chain, 8L)
  let dst = FixedArray::make(1, b'.')
  assert_eq(@async_io.AsyncRead::read(take, dst, max_len=0), 0)
  assert_eq(
    @async_io.AsyncRead::poll_read(take, dst, offset=0, max_len=0),
    Some(0),
  )
  let result = @async_io.read_to_shared_bytes(take)
  assert_eq(result.to_bytes(), b"01234567")
  assert_true(physical_equal(result.as_bytes_view().data(), input))
  assert_eq(take.remaining(), 0L)
  assert_eq(@async_io.read_to_end(take.into_inner()), b"89")
  @async_io.AsyncClose::close(a)
  assert_true(@async_io.AsyncClose::is_closed(a))
  assert_eq(failure(() => @async_io.read_to_end(a)).kind, Closed)
}

///|
priv struct Counter {
  mut remaining : Int64
}

///|
impl @async_io.AsyncRead for Counter with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  let n = (dst.length() - offset).min(max_len).to_int64().min(self.remaining)
  self.remaining -= n
  n.to_int()
}

///|
impl @async_io.AsyncWrite for Counter with fn write(self, src, offset~, len~) {
  @io.check_range(src.length(), offset, len, "write")
  self.remaining -= len.to_int64()
  len
}

///|
impl @async_io.AsyncWrite for Counter with fn flush(_) {
  ()
}

///|
async test "bounded scratch path counts beyond four GiB without allocating the stream" {
  let size = 0x100000015L
  let r : Counter = { remaining: size, }
  let w : Counter = { remaining: size, }
  assert_eq(@async_io.copy(r, w, buffer_size=1048576), size)
  assert_eq((r.remaining, w.remaining), (0L, 0L))
}

///|
priv struct Storm {
  mut calls : Int32
}

///|
impl @async_io.AsyncRead for Storm with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, max_len, "read")
  self.calls += 1
  if self.calls > 1000 {
    return 0
  }
  raise @io.io_error(Interrupted, "storm")
}

///|
async test "even an immediately interrupted read loop can be cancelled" {
  let r : Storm = { calls: 0, }
  @async.with_task_group(g => {
    let task = g.spawn(() => @async_io.read_to_end(r))
    @async.pause()
    assert_true(r.calls > 0 && r.calls < 1000)
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      e => raise e
    } noraise {
      _ => fail("unexpected EOF")
    }
  })
}

///|
priv struct InterruptOnce {
  seen : Array[Bytes]
}

///|
impl @async_io.AsyncWrite for InterruptOnce with fn poll_write_shared(
  self,
  bytes,
) {
  self.seen.push(bytes.to_bytes())
  if self.seen.length() == 1 {
    raise @io.io_error(Interrupted, "poll")
  }
  Some(bytes.len())
}

///|
impl @async_io.AsyncWrite for InterruptOnce with fn write(_, src, offset~, len~) {
  @io.check_range(src.length(), offset, len, "write")
  fail("a retry must preserve shared ownership")
}

///|
impl @async_io.AsyncWrite for InterruptOnce with fn flush(_) {
  ()
}

///|
async test "an interrupted ready write retries the same chunk before reading again" {
  let w : InterruptOnce = { seen: [], }
  let r = @async_io.AsyncMemoryReader::new(b"12345")
  let progress = []
  assert_eq(
    @async_io.copy(r, w, buffer_size=3, on_progress=p => {
      progress.push(p.bytes_copied)
    }),
    5L,
  )
  assert_eq(w.seen, [b"123", b"123", b"45"])
  assert_eq(progress, [3L, 5L])
  let w : InterruptOnce = { seen: [], }
  @async_io.write_all_shared(w, @buffer.SharedBytes::from_bytes(b"data"))
  @async_io.AsyncWrite::shutdown(w)
  assert_eq(w.seen, [b"data", b"data"])
}

///|
async test "buffered bypass validates short writes, supports empty requests, and preserves backpressure" {
  let output = SlowWriter::new()
  let w = @async_io.AsyncBufWriter::new(output, capacity=2)
  assert_eq(@async_io.AsyncWrite::poll_write(w, b"", offset=0, len=0), Some(0))
  assert_eq(@async_io.AsyncWrite::write(w, b"", offset=0, len=0), 0)
  let packet = @buffer.SharedBytes::from_bytes(b"abc")
  @async_io.write_all_shared(w, packet)
  ignore(w.finish())
  assert_eq(Bytes::from_array(output.out), b"abc")
  let read = @async_io.AsyncMemoryReader::new(b"abc")
  let (a, b) = @async_io.duplex(capacity=1)
  let buf = @async_io.AsyncBufStream::new(read, a, capacity=2)
  assert_true(@async_io.AsyncWrite::is_write_cancel_safe(buf))
  assert_eq(@async_io.AsyncRead::read(buf, FixedArray::make(3, b'_')), 3)
  @async.with_task_group(g => {
    let send = g.spawn(() => {
      @async_io.write_all(buf, b"123")
      @async_io.AsyncWrite::shutdown(buf)
    })
    assert_eq(@async_io.read_to_end(b), b"123")
    send.wait()
  })
}

///|
/// A device that is always ready, yet only commits one byte per call.
priv struct ByteDevice {
  out : Array[Byte]
  mut reads : Int32
}

///|
impl @async_io.AsyncWrite for ByteDevice with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  if len == 0 {
    return Some(0)
  }
  self.out.push(src[offset])
  Some(1)
}

///|
impl @async_io.AsyncWrite for ByteDevice with fn poll_write_shared(self, src) {
  @async_io.AsyncWrite::poll_write(
    self,
    src.as_bytes_view().data(),
    offset=src.as_bytes_view().start_offset(),
    len=src.len(),
  )
}

///|
impl @async_io.AsyncWrite for ByteDevice with fn write(self, src, offset~, len~) {
  @async_io.AsyncWrite::poll_write(self, src, offset~, len~).unwrap()
}

///|
impl @async_io.AsyncWrite for ByteDevice with fn flush(_) {
  ()
}

///|
impl @async_io.AsyncRead for ByteDevice with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  if max_len == 0 || self.reads == self.out.length() {
    return 0
  }
  dst[offset] = self.out[self.reads]
  self.reads += 1
  1
}

///|
async test "short operations yield even inside one large chunk and resume at the exact suffix" {
  let bytes = Bytes::makei(16384, i => (i % 251).to_byte())
  for mode in 0..<3 {
    let device : ByteDevice = { out: [], reads: 0, }
    @async.with_task_group(g => {
      let work = g.spawn(() => {
        match mode {
          0 => {
            let r = @async_io.AsyncMemoryReader::new(bytes)
            assert_eq(
              @async_io.copy(r, device, buffer_size=bytes.length()),
              bytes.length().to_int64(),
            )
          }
          1 => @async_io.write_all(device, bytes)
          _ => {
            let w = @async_io.AsyncBufWriter::new(
              device,
              capacity=bytes.length() + 1,
            )
            @async_io.write_all(w, bytes)
            @async_io.AsyncWrite::flush(w)
          }
        }
      })
      @async.pause()
      assert_true(
        device.out.length() > 0 && device.out.length() < bytes.length(),
      )
      work.wait()
      assert_eq(Bytes::from_array(device.out), bytes)
      let dst = FixedArray::make(bytes.length(), b'_')
      let read = g.spawn(() => @async_io.AsyncRead::read_exact(device, dst))
      @async.pause()
      assert_true(device.reads > 0 && device.reads < bytes.length())
      read.wait()
      assert_eq(dst.unsafe_reinterpret_as_bytes(), bytes)
    })
  }
}

///|
async test "copy cancellation completes an in-flight chunk without prefetching another" {
  let r = @async_io.AsyncMemoryReader::new(b"firstsecond")
  let w = SlowWriter::new()
  let done = []
  @async.with_task_group(g => {
    let copy = g.spawn(() => {
      @async_io.copy(r, w, buffer_size=5, on_progress=p => {
        done.push(p.bytes_copied)
      })
    })
    @async.pause()
    assert_eq(w.out, [b'f'])
    copy.cancel()
    try copy.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      err => raise err
    } noraise {
      _ => fail("copy ignored cancellation")
    }
  })
  assert_eq(Bytes::from_array(w.out), b"first")
  assert_eq(@async_io.read_to_end(r), b"second")
  assert_eq(done, [5L])
  assert_eq(w.flushes, 0)
}
