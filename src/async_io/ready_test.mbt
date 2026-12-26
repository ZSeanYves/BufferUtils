///|
/// The second read and the first short write's suffix must actually suspend.
/// Any other fallback is a lost readiness signal.
priv struct AlternatingReader {
  inner : @async_io.AsyncMemoryReader
  mut polls : Int32
}

///|
impl AsyncRead for AlternatingReader with fn poll_read(
  self,
  destination,
  offset~,
  max_len~,
) {
  self.polls += 1
  if self.polls == 2 {
    return None
  }
  @async_io.AsyncRead::poll_read(self.inner, destination, offset~, max_len~)
}

///|
impl AsyncRead for AlternatingReader with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  assert_eq(self.polls, 2)
  @async.pause()
  @async_io.AsyncRead::read(self.inner, destination, offset~, max_len~)
}

///|
priv struct AlternatingWriter {
  out : Array[Byte]
  limit : Int32
  mut flushed : Bool
}

///|
impl AsyncWrite for AlternatingWriter with fn poll_write(
  self,
  source,
  offset~,
  len~,
) {
  if self.out.length() == 1 {
    return None
  }
  if self.out.length() == self.limit {
    return Some(0)
  }
  let n = Int32::min(1, len)
  if n > 0 {
    self.out.push(source[offset])
  }
  Some(n)
}

///|
impl AsyncWrite for AlternatingWriter with fn write(self, source, offset~, len~) {
  assert_eq(self.out.length(), 1)
  assert_eq(offset, 1)
  assert_eq(len, 3)
  @async.pause()
  self.out.push(source[offset])
  1
}

///|
impl AsyncWrite for AlternatingWriter with fn flush(self) {
  assert_false(self.flushed)
  self.flushed = true
}

///|
async test "copy resumes a ready short write and a pending read at the exact suffix" {
  for limit in [6, 20] {
    let reader : AlternatingReader = {
      inner: @async_io.AsyncMemoryReader::new(b"abcdefghij"),
      polls: 0,
    }
    let writer : AlternatingWriter = { out: [], limit, flushed: false, }
    let copied = @async_io.copy(reader, writer, buffer_size=4) catch {
      @syncio.IoError::Io(failure) => {
        assert_eq(failure.kind, @syncio.WriteZero)
        failure.progress
      }
      err => raise err
    }
    if limit == 6 {
      assert_eq(copied, 6L)
      assert_eq(Bytes::from_array(writer.out), b"abcdef")
      assert_false(writer.flushed)
      assert_eq(reader.polls, 2)
    } else {
      assert_eq(copied, 10L)
      assert_eq(Bytes::from_array(writer.out), b"abcdefghij")
      assert_true(writer.flushed)
      assert_eq(reader.polls, 4)
    }
  }
}

///|
async test "cancellation while waiting for a ready prefix's suffix commits only the current chunk" {
  let reader : AlternatingReader = {
    inner: @async_io.AsyncMemoryReader::new(b"abcdefgh"),
    polls: 0,
  }
  let writer : AlternatingWriter = { out: [], limit: 20, flushed: false, }
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.copy(reader, writer, buffer_size=4))
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      error => raise error
    } noraise {
      _ => fail("copy continued after cancellation")
    }
  })
  assert_eq(Bytes::from_array(writer.out), b"abcd")
  assert_eq(reader.polls, 1)
  assert_false(writer.flushed)
}

///|
async fn[R : AsyncRead] check_ready_yield(reader : R, length : Int32) -> Unit {
  let sink = @async_io.AsyncMemoryWriter::new()
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.copy(reader, sink, buffer_size=2))
    @async.pause()
    let committed = sink.to_shared_bytes().len()
    assert_true(committed > 0 && committed < length && committed % 2 == 0)
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      error => raise error
    } noraise {
      _ => fail("always-ready stream starved its peer")
    }
    assert_eq(sink.to_shared_bytes().len(), committed)
    assert_eq(@async_io.read_to_end(reader).length(), length - committed)
  })
}

///|
async test "ready shared and buffered copies yield at complete chunks" {
  let bytes = Bytes::make(65536, b'x')
  check_ready_yield(@async_io.AsyncMemoryReader::new(bytes[:]), bytes.length())
  let buffered = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(bytes[:]),
    capacity=7,
  )
  check_ready_yield(buffered, bytes.length())
}

///|
async test "polling buffered halves respects offsets, full buffers and direct writes" {
  let sink = @async_io.AsyncMemoryWriter::new()
  let stream = @async_io.AsyncBufStream::new(
    @async_io.AsyncMemoryReader::new(b"abcdef"),
    sink,
    capacity=3,
  )
  let target = FixedArray::make(5, b'_')
  assert_eq(
    @async_io.AsyncRead::poll_read(stream, target, offset=1, max_len=2),
    Some(2),
  )
  assert_eq(
    @async_io.AsyncRead::poll_read(stream, target, offset=3, max_len=2),
    Some(1),
  )
  assert_eq(target.unsafe_reinterpret_as_bytes(), b"_abc_")
  assert_eq(
    @async_io.AsyncRead::poll_read(stream, target, offset=1, max_len=3),
    Some(3),
  )
  assert_eq(target.unsafe_reinterpret_as_bytes(), b"_def_")
  assert_eq(
    @async_io.AsyncWrite::poll_write(stream, b"_ab_", offset=1, len=2),
    Some(2),
  )
  let range = @buffer.SharedBytes::from_bytes(b"_cd_"[1:3])
  assert_eq(@async_io.AsyncWrite::poll_write_shared(stream, range), Some(1))
  assert_eq(@async_io.AsyncWrite::poll_write_shared(stream, range), None)
  assert_eq(
    @async_io.AsyncWrite::poll_write(stream, b"", offset=0, len=0),
    Some(0),
  )
  assert_eq(sink.to_bytes(), b"")
  @async_io.AsyncWrite::flush(stream)
  assert_eq(
    @async_io.AsyncWrite::poll_write(stream, b"deff", offset=0, len=3),
    Some(3),
  )
  assert_eq(sink.to_bytes(), b"abcdef")
}

///|
async test "duplex readiness distinguishes pending, retained slices, EOF and closed peers" {
  let (tx, rx) = @async_io.duplex(capacity=3)
  let bytes = b"_abcdef_"
  let source = @buffer.SharedBytes::from_bytes(bytes[1:7])
  assert_true(@async_io.AsyncRead::poll_read_shared(rx, max_len=2) is None)
  assert_eq(
    @async_io.AsyncWrite::poll_write_shared(tx, source.prefix(0)),
    Some(0),
  )
  assert_eq(@async_io.AsyncWrite::poll_write_shared(tx, source), Some(3))
  assert_eq(@async_io.AsyncWrite::poll_write_shared(tx, source.suffix(3)), None)
  guard @async_io.AsyncRead::poll_read_shared(rx, max_len=2) is Some(first) else {
    fail("queued range was pending")
  }
  assert_true(physical_equal(first.as_bytes_view().data(), bytes))
  assert_eq(first.to_bytes(), b"ab")
  assert_eq(
    @async_io.AsyncWrite::poll_write_shared(tx, source.suffix(3)),
    Some(3),
  )
  @async_io.AsyncWrite::shutdown(tx)
  assert_eq(@async_io.read_to_end(rx), b"cdef")
  assert_true(
    @async_io.AsyncRead::poll_read_shared(rx, max_len=1) is Some(eof) &&
    eof.is_empty(),
  )
  @async_io.AsyncClose::close(tx)
  let broken = try {
    ignore(@async_io.AsyncWrite::poll_write_shared(rx, source))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.BrokenPipe)
  }
  assert_true(broken)
}

///|
async test "pending buffered operations leave borrowed ranges and stream positions intact" {
  let inner : TestDuplex = { incoming: b"abc", position: 0, outgoing: [], }
  let stream = @async_io.AsyncBufStream::new(inner, inner, capacity=3)
  let data = FixedArray::make(3, b'_')
  assert_eq(
    @async_io.AsyncRead::poll_read(stream, data, offset=1, max_len=1),
    None,
  )
  assert_eq(data.unsafe_reinterpret_as_bytes(), b"___")
  assert_eq(inner.position, 0)
  assert_eq(
    @async_io.AsyncWrite::poll_write(stream, b"abc", offset=0, len=3),
    None,
  )
  assert_eq(inner.outgoing.length(), 0)
  assert_eq(@async_io.copy(stream, stream, buffer_size=3), 3L)
  assert_eq(Bytes::from_array(inner.outgoing), b"abc")
}

///|
async test "a suspended shared read observes shutdown after the last ready bytes" {
  let (tx, rx) = @async_io.duplex()
  let source = @buffer.SharedBytes::from_bytes(b"last")
  assert_eq(@async_io.AsyncWrite::poll_write_shared(tx, source), Some(4))
  let sink = @async_io.AsyncMemoryWriter::new()
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.copy(rx, sink))
    @async.pause()
    assert_eq(sink.to_bytes(), b"last")
    @async_io.AsyncWrite::shutdown(tx)
    assert_eq(task.wait(), 4L)
  })
}
