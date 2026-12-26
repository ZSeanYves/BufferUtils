///|
struct SharedPendingReader {
  mut calls : Int32
}

///|
impl AsyncRead for SharedPendingReader with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if max_len == 0 {
    return 0
  }
  if self.calls == 0 {
    self.calls += 1
    @async.pause()
    destination[offset] = b'p'
    return 1
  }
  0
}

///|
struct SharedReadCancelReader {
  mut calls : Int32
}

///|
struct InvalidSharedReader {}

///|
impl AsyncRead for InvalidSharedReader with fn read(
  _self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  ignore(max_len)
  destination.length() + 1
}

///|
impl AsyncRead for SharedReadCancelReader with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if max_len == 0 {
    return 0
  }
  if self.calls == 0 {
    self.calls += 1
    destination[offset] = b'r'
    return 1
  }
  @async.pause()
  0
}

///|
struct SharedWriteCancelWriter {
  output : Array[Byte]
  mut calls : Int32
}

///|
struct SharedPartialThenZeroWriter {
  output : Array[Byte]
  limit : Int32
}

///|
impl AsyncWrite for SharedPartialThenZeroWriter with fn write(
  self,
  source,
  offset~,
  len~,
) {
  let count = Int32::min(self.limit - self.output.length(), len)
  for i in 0..<count {
    self.output.push(source[offset + i])
  }
  count
}

///|
impl AsyncWrite for SharedPartialThenZeroWriter with fn flush(_self) {
  ()
}

///|
impl AsyncWrite for SharedWriteCancelWriter with fn write(
  self,
  source,
  offset~,
  len~,
) {
  if self.calls == 0 {
    let count = Int32::min(2, len)
    for i in 0..<count {
      self.output.push(source[offset + i])
    }
    self.calls += 1
    @async.pause()
    return count
  }
  // A cancellation requested during the first write is already pending here.
  // Copy must let this write suspend and finish before leaving the chunk.
  @async.pause()
  let count = len
  for i in 0..<count {
    self.output.push(source[offset + i])
  }
  self.calls += 1
  count
}

///|
impl AsyncWrite for SharedWriteCancelWriter with fn flush(_self) {
  ()
}

///|
async test "async shared streaming preserves ownership and ranges" {
  let bytes = b"_payload_"
  let reader = @async_io.AsyncMemoryReader::new(bytes[1:8])
  let shared = @async_io.read_to_shared_bytes(reader)
  assert_eq(shared.to_bytes(), b"payload")
  assert_true(physical_equal(bytes, shared.as_bytes_view().data()))
  let clone = shared.clone()
  assert_true(
    physical_equal(shared.as_bytes_view().data(), clone.as_bytes_view().data()),
  )
  let materialized = @async_io.read_to_end(
    @async_io.AsyncMemoryReader::new(b"payload"[:]),
  )
  assert_false(physical_equal(shared.as_bytes_view().data(), materialized))

  let source = @buffer.SharedBytes::from_array(
    [b'_', b'a', b'b', b'c', b'd', b'e', b'f', b'_'][:],
  )
  let partial : ShortAsyncWriter = { output: [], max_chunk: 2, }
  assert_eq(@async_io.write_shared(partial, source, offset=1, len=4), 2)
  assert_eq(Bytes::from_array(partial.output), b"ab")
  let complete : ShortAsyncWriter = { output: [], max_chunk: 2, }
  @async_io.write_all_shared(complete, source, offset=1, len=6)
  assert_eq(Bytes::from_array(complete.output), b"abcdef")
  assert_eq(
    @async_io.read_to_shared_bytes(@async_io.AsyncMemoryReader::new(b""[:])).len(),
    0,
  )
}

///|
async test "async shared streaming preserves pending then EOF" {
  let pending : SharedPendingReader = { calls: 0, }
  assert_eq(@async_io.read_to_shared_bytes(pending).to_bytes(), b"p")
}

///|
struct HybridReader {
  mut prefix : @buffer.SharedBytes?
  tail : @async_io.AsyncMemoryReader
}

///|
impl AsyncRead for HybridReader with fn try_read_shared(self, max_len~) {
  // Return the entire prefix to also exercise an over-reporting reader.
  ignore(max_len)
  let prefix = self.prefix
  self.prefix = None
  prefix
}

///|
impl AsyncRead for HybridReader with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  @async_io.AsyncRead::read(self.tail, destination, offset~, max_len~)
}

///|
async test "copy switches to scratch after a shared prefix and rejects over-reporting" {
  let prefix = @buffer.SharedBytes::from_bytes(b"abc"[:])
  let tail = @async_io.AsyncMemoryReader::new(b"defgh"[:])
  let source : HybridReader = { prefix: Some(prefix), tail, }
  let sink = @async_io.AsyncMemoryWriter::new()
  let rejected = try {
    ignore(@async_io.copy(source, sink, buffer_size=2))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.ContractViolation)
  }
  assert_true(rejected)
  assert_eq(sink.to_bytes(), b"")
  source.prefix = Some(prefix)
  assert_eq(@async_io.copy(source, sink, buffer_size=3), 8L)
  assert_eq(sink.to_bytes(), b"abcdefgh")
}

///|
async test "take over a chain shares adjacent slices and leaves the unread suffix" {
  let bytes = b"_abcdefghij_"
  let left = @async_io.AsyncMemoryReader::new(bytes[1:4])
  let right = @async_io.AsyncMemoryReader::new(bytes[4:11])
  let chain = @async_io.AsyncChain::new(left, right)
  let take = @async_io.AsyncTake::new(chain, 8L)
  assert_true(
    @async_io.AsyncRead::try_read_shared(chain, max_len=0) is Some(v) &&
    v.is_empty(),
  )
  let sink = @async_io.AsyncMemoryWriter::new()
  assert_eq(@async_io.copy(take, sink, buffer_size=2), 8L)
  let saved = sink.to_shared_bytes()
  assert_true(physical_equal(saved.as_bytes_view().data(), bytes))
  assert_eq(saved.as_bytes_view().start_offset(), 1)
  assert_eq(saved.to_bytes(), b"abcdefgh")
  assert_eq(take.remaining(), 0L)
  assert_eq(@async_io.read_to_end(chain), b"ij")
}

///|
async test "take over a chain resumes plain reads after a shared prefix" {
  let first = @async_io.AsyncMemoryReader::new(b"abc")
  let second : TestDuplex = { incoming: b"defgh", position: 0, outgoing: [], }
  let chain = @async_io.AsyncChain::new(first, second)
  let take = @async_io.AsyncTake::new(chain, 6L)
  let sink : SharedPartialThenZeroWriter = { output: [], limit: 5, }
  let progress = @async_io.copy(take, sink, buffer_size=4) catch {
    @syncio.IoError::Io(failure) => {
      assert_eq(failure.kind, @syncio.WriteZero)
      failure.progress
    }
    err => raise err
  }
  assert_eq(progress, 5L)
  assert_eq(Bytes::from_array(sink.output), b"abcde")
  assert_eq(take.remaining(), 0L)
  assert_eq(@async_io.read_to_end(chain), b"gh")
}

///|
async fn[R : AsyncRead] check_negative_shared_read(reader : R) -> Unit {
  let rejected = try {
    ignore(@async_io.AsyncRead::try_read_shared(reader, max_len=-1))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_true(rejected)
}

///|
async test "invalid shared requests leave both plain and shared readers untouched" {
  let first : TestDuplex = { incoming: b"abc", position: 0, outgoing: [], }
  let second = @async_io.AsyncMemoryReader::new(b"def")
  let chain = @async_io.AsyncChain::new(first, second)
  let take = @async_io.AsyncTake::new(chain, 5L)
  check_negative_shared_read(take)
  check_negative_shared_read(chain)
  check_negative_shared_read(second)
  assert_true(@async_io.AsyncRead::try_read_shared(take, max_len=1) is None)
  assert_eq(take.remaining(), 5L)
  let sink = @async_io.AsyncMemoryWriter::new()
  assert_eq(@async_io.copy(take, sink, buffer_size=2), 5L)
  assert_eq(sink.to_bytes(), b"abcde")
  assert_eq(@async_io.read_to_end(chain), b"f")
}

///|
async test "shared take rejects oversized ranges before decrementing its limit" {
  let prefix = @buffer.SharedBytes::from_bytes(b"abc")
  let reader : HybridReader = {
    prefix: Some(prefix),
    tail: @async_io.AsyncMemoryReader::new(b""),
  }
  let take = @async_io.AsyncTake::new(reader, 2L)
  let rejected = try {
    ignore(@async_io.AsyncRead::try_read_shared(take, max_len=8))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.ContractViolation)
  }
  assert_true(rejected)
  assert_eq(take.remaining(), 2L)
}

///|
async test "plain async reader fills the owned allocation across growth and EOF" {
  for size in [0, 8191, 8192, 8193, 20001] {
    let bytes = Bytes::makei(size, i => (i % 251).to_byte())
    let reader = @async_io.AsyncBufReader::new(
      @async_io.AsyncMemoryReader::new(bytes[:]),
      capacity=31,
    )
    let result = @async_io.read_to_shared_bytes(reader)
    assert_eq(result.to_bytes(), bytes)
    assert_eq(@async_io.read_to_shared_bytes(reader).len(), 0)
  }
}

///|
async test "async shared read rejects invalid progress" {
  let invalid = try {
    ignore(@async_io.read_to_shared_bytes(InvalidSharedReader::{ }))
    false
  } catch {
    error => async_error_has_kind(error, @syncio.ContractViolation)
  }
  assert_true(invalid)
}

///|
async test "async shared write rejects invalid ranges and progress" {
  let source = @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:])
  let invalid_range = try {
    ignore(
      @async_io.write_shared(
        @async_io.AsyncMemoryWriter::new(),
        source,
        offset=2,
        len=2,
      ),
    )
    false
  } catch {
    error => async_error_has_kind(error, @syncio.InvalidInput)
  }
  assert_true(invalid_range)

  let invalid_all = try {
    @async_io.write_all_shared(
      @async_io.AsyncMemoryWriter::new(),
      source,
      offset=2,
      len=2,
    )
    false
  } catch {
    error => async_error_has_kind(error, @syncio.InvalidInput)
  }
  assert_true(invalid_all)

  let zero = try {
    @async_io.write_all_shared(AlwaysZeroAsyncWriter::Zero, source)
    false
  } catch {
    error => async_error_has_kind(error, @syncio.WriteZero)
  }
  assert_true(zero)

  let invalid_progress = try {
    ignore(
      @async_io.write_shared(InvalidAsyncWriter::InvalidAsyncWriter, source),
    )
    false
  } catch {
    error => async_error_has_kind(error, @syncio.ContractViolation)
  }
  assert_true(invalid_progress)
  let invalid_all_progress = try {
    @async_io.write_all_shared(InvalidAsyncWriter::InvalidAsyncWriter, source)
    false
  } catch {
    error => async_error_has_kind(error, @syncio.ContractViolation)
  }
  assert_true(invalid_all_progress)
}

///|
async test "async shared write reports cumulative failure progress" {
  let source = @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:])
  let partial : PartialThenFailWriter = { output: [], calls: 0, }
  let progress = try {
    @async_io.write_all_shared(partial, source)
    -1L
  } catch {
    @syncio.IoError::Io(failure) => failure.progress
    _ => -1L
  }
  assert_eq(progress, 2)
  assert_eq(Bytes::from_array(partial.output), b"ab")

  let zero : SharedPartialThenZeroWriter = { output: [], limit: 2, }
  let zero_progress = try {
    @async_io.write_all_shared(zero, source)
    -1L
  } catch {
    @syncio.IoError::Io(failure) => failure.progress
    _ => -1L
  }
  assert_eq(zero_progress, 2)
  assert_eq(Bytes::from_array(zero.output), b"ab")
}

///|
async fn[R : AsyncRead] check_stalled_copy(reader : R) -> Unit {
  let sink : SharedPartialThenZeroWriter = { output: [], limit: 6, }
  try {
    ignore(@async_io.copy(reader, sink, buffer_size=4))
    fail("copy should report the stalled writer")
  } catch {
    @syncio.IoError::Io(failure) => {
      assert_eq(failure.kind, @syncio.WriteZero)
      assert_eq(failure.progress, 6L)
    }
    err => raise err
  }
  assert_eq(Bytes::from_array(sink.output), b"abcdef")
  assert_eq(@async_io.read_to_end(reader), b"ij")
}

///|
async test "copy counts both complete chunks and the failing chunk's prefix" {
  check_stalled_copy(@async_io.AsyncMemoryReader::new(b"_abcdefghij_"[1:11]))
  check_stalled_copy(TestDuplex::{
    incoming: b"abcdefghij",
    position: 0,
    outgoing: [],
  })
}

///|
suberror SinkFailure {
  StoppedWriting
  FailedFlush
}

///|
struct CustomErrorWriter {}

///|
impl AsyncWrite for CustomErrorWriter with fn write(
  _self,
  _bytes,
  offset~,
  len~,
) {
  if offset != 0 {
    raise StoppedWriting
  }
  Int32::min(1, len)
}

///|
impl AsyncWrite for CustomErrorWriter with fn flush(_self) {
  raise FailedFlush
}

///|
async test "copy preserves custom writer errors on retry and flush" {
  let writer = CustomErrorWriter::{ }
  let plain : TestDuplex = { incoming: b"ab", position: 0, outgoing: [], }
  let retry_failed = try {
    ignore(@async_io.copy(plain, writer))
    false
  } catch {
    StoppedWriting => true
    err => raise err
  }
  assert_true(retry_failed)
  let flush_failed = try {
    ignore(@async_io.copy(@async_io.AsyncMemoryReader::new(b"x"), writer))
    false
  } catch {
    FailedFlush => true
    err => raise err
  }
  assert_true(flush_failed)
}

///|
async test "async shared read cancellation occurs after completed chunk" {
  let reader : SharedReadCancelReader = { calls: 0, }
  let cancelled = Ref(false)
  @async.with_task_group(group => {
    let task = group.spawn(() => ignore(@async_io.read_to_shared_bytes(reader)))
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => cancelled.val = true
      error => raise error
    } noraise {
      _ => fail("shared read cancellation unexpectedly completed")
    }
  })
  assert_eq(reader.calls, 1)
  assert_true(cancelled.val)
}

///|
async test "async shared write cancellation preserves committed short write" {
  let writer : SharedWriteCancelWriter = { output: [], calls: 0, }
  let source = @buffer.SharedBytes::from_array(
    [b'a', b'b', b'c', b'd', b'e', b'f'][:],
  )
  let cancelled = Ref(false)
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.write_all_shared(writer, source))
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => cancelled.val = true
      error => raise error
    } noraise {
      _ => fail("shared write cancellation unexpectedly completed")
    }
  })
  assert_true(cancelled.val)
  assert_eq(Bytes::from_array(writer.output), b"ab")
}

///|
async fn[R : AsyncRead] check_copy_cancellation(reader : R) -> Unit {
  let writer : SharedWriteCancelWriter = { output: [], calls: 0, }
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.copy(reader, writer, buffer_size=4))
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      error => raise error
    } noraise {
      _ => fail("copy continued past the cancelled chunk")
    }
  })
  assert_eq(Bytes::from_array(writer.output), b"abcd")
  assert_eq(@async_io.read_to_end(reader), b"efgh")
}

///|
async test "copy observes cancellation after finishing the current chunk" {
  check_copy_cancellation(@async_io.AsyncMemoryReader::new(b"abcdefgh"))
  check_copy_cancellation(TestDuplex::{
    incoming: b"abcdefgh",
    position: 0,
    outgoing: [],
  })
}

///|
async test "buffered flush cancellation leaves exactly the unwritten tail for retry" {
  let sink : SharedWriteCancelWriter = { output: [], calls: 0, }
  let writer = @async_io.AsyncBufWriter::new(sink, capacity=8)
  @async_io.write_all(writer, b"abcdef")
  @async.with_task_group(group => {
    let task = group.spawn(() => @async_io.AsyncWrite::flush(writer))
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      error => raise error
    } noraise {
      _ => fail("flush continued after cancellation")
    }
  })
  assert_eq(Bytes::from_array(sink.output), b"ab")
  assert_eq(writer.buffered_len(), 4)
  @async_io.AsyncWrite::flush(writer)
  assert_eq(Bytes::from_array(sink.output), b"abcdef")
}

///|
async test "copy and duplex preserve a sliced backing through short shared writes" {
  let bytes = Bytes::makei(10023, i => (i % 251).to_byte())
  let reader = @async_io.AsyncMemoryReader::new(bytes[7:10007])
  let (outgoing, incoming) = @async_io.duplex(capacity=257)
  let sink = @async_io.AsyncMemoryWriter::new()
  @async.with_task_group(group => {
    let sending = group.spawn(() => {
      let total = @async_io.copy(reader, outgoing, buffer_size=1024)
      @async_io.AsyncWrite::shutdown(outgoing)
      total
    })
    assert_eq(@async_io.copy(incoming, sink, buffer_size=103), 10000L)
    assert_eq(sending.wait(), 10000L)
  })
  let snapshot = sink.to_shared_bytes()
  assert_true(physical_equal(snapshot.as_bytes_view().data(), bytes))
  assert_eq(snapshot.as_bytes_view().start_offset(), 7)
  assert_eq(snapshot.to_bytes(), bytes[7:10007].to_owned())
  @async_io.write_all(sink, b"!")
  assert_eq(snapshot.len(), 10000)
  assert_eq(sink.to_bytes().length(), 10001)
  assert_false(
    physical_equal(
      snapshot.as_bytes_view().data(),
      sink.to_shared_bytes().as_bytes_view().data(),
    ),
  )
}

///|
async test "duplex copies borrowed bytes and retains immutable ranges" {
  let (outgoing, incoming) = @async_io.duplex(capacity=3)
  assert_eq(@async_io.write_shared(outgoing, @buffer.SharedBytes::new()), 0)
  let scratch = FixedArray::make(3, b'a')
  @async_io.write_all(outgoing, scratch.unsafe_reinterpret_as_bytes())
  scratch[1] = b'b'
  assert_eq(incoming.read_shared(max_len=0).len(), 0)
  assert_eq(incoming.read_shared().to_bytes(), b"aaa")
  let source = @buffer.SharedBytes::from_bytes(b"abcdef")
  assert_eq(@async_io.write_shared(outgoing, source, offset=1), 3)
  let prefix = incoming.read_shared(max_len=2)
  assert_eq(prefix.to_bytes(), b"bc")
  assert_true(
    physical_equal(prefix.as_bytes_view().data(), source.as_bytes_view().data()),
  )
  assert_eq(incoming.read_shared().to_bytes(), b"d")
  @async_io.AsyncWrite::shutdown(outgoing)
  let closed = try {
    ignore(@async_io.write_shared(outgoing, source))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.Closed)
  }
  assert_true(closed)
}

///|
struct WideStream {
  mut remaining : Int64
  mut written : Int64
}

///|
/// Logical zero stream. The copy buffer is zero-initialized and never modified.
impl AsyncRead for WideStream with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  let count = Int64::min(self.remaining, max_len.to_int64())
  self.remaining -= count
  count.to_int()
}

///|
impl AsyncWrite for WideStream with fn write(self, _data, offset~, len~) {
  ignore(offset)
  self.written += len.to_int64()
  len
}

///|
impl AsyncWrite for WideStream with fn flush(_self) {
  ()
}

///|
async test "copy counts past 32 bits while reusing a bounded scratch buffer" {
  let total = 4294967303L
  let stream : WideStream = { remaining: total, written: 0L, }
  assert_eq(@async_io.copy(stream, stream, buffer_size=1048576), total)
  assert_eq(stream.written, total)
  assert_eq(stream.remaining, 0L)
}

///|
async test "copy reports bytes accepted before EOF flush failure and preserves the tail" {
  let inner : PartialThenFailWriter = { output: [], calls: 0, }
  let writer = @async_io.AsyncBufWriter::new(inner, capacity=8)
  let source = @async_io.AsyncMemoryReader::new(b"abcdef"[:])
  let failed = try {
    ignore(@async_io.copy(source, writer, buffer_size=3))
    false
  } catch {
    @syncio.IoError::Io(failure) => {
      assert_eq(failure.kind, @syncio.BrokenPipe)
      assert_eq(failure.progress, 6L)
      true
    }
    err => raise err
  }
  assert_true(failed)
  let (recovered, tail) = writer.into_parts()
  assert_eq(Bytes::from_array(recovered.output), b"ab")
  assert_eq(tail.to_bytes(), b"cdef")
}

///|
async test "shared operations respect close and range checks" {
  let reader = @async_io.AsyncMemoryReader::new(b"abc"[:])
  let writer = @async_io.AsyncMemoryWriter::new()
  @async_io.AsyncClose::close(reader)
  @async_io.AsyncClose::close(writer)
  let closed_read = try {
    ignore(@async_io.read_to_shared_bytes(reader))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.Closed)
  }
  assert_true(closed_read)
  let closed_write = try {
    ignore(
      @async_io.write_shared(writer, @buffer.SharedBytes::from_bytes(b"abc"[:])),
    )
    false
  } catch {
    err => async_error_has_kind(err, @syncio.Closed)
  }
  assert_true(closed_write)
  let (left, right) = @async_io.duplex()
  let invalid = try {
    ignore(left.read_shared(max_len=-1))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_true(invalid)
  @async_io.AsyncClose::close(left)
  @async_io.AsyncClose::close(right)
}

///|
async test "TCP endpoints report malformed addresses and out-of-range ports" {
  let invalid_address = try {
    ignore(@async_io.AsyncTcpListener::bind("missing-port"))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_true(invalid_address)
  for port in [-1, 65536] {
    let invalid = try {
      ignore(@async_io.AsyncTcpStream::connect("127.0.0.1", port))
      false
    } catch {
      err => async_error_has_kind(err, @syncio.InvalidInput)
    }
    assert_true(invalid)
  }
}
