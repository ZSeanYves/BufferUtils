///|
#warnings("-result_error_return")
fn[T, E : Error] capture_io_result(f : () -> T raise E) -> Result[T, E] {
  try f() |> Ok catch {
    error => Err(error)
  }
}

///|
struct ProbeReader {
  data : Bytes
  max_chunk : Int32
  mut position : Int32
  mut calls : Int32
}

///|
fn ProbeReader::new(
  data : Bytes,
  max_chunk~ : Int32 = 2147483647,
) -> ProbeReader {
  { data, max_chunk, position: 0, calls: 0, }
}

///|
impl Read for ProbeReader with fn read(self, dst, offset, length) {
  self.calls += 1
  let count = Int32::min(
    Int32::min(length, self.data.length() - self.position),
    self.max_chunk,
  )
  for i in 0..<count {
    dst[offset + i] = self.data[self.position + i]
  }
  self.position += count
  count
}

///|
struct ProbeWriter {
  data : Array[Byte]
  max_chunk : Int32
  mut calls : Int32
  mut flushes : Int32
}

///|
fn ProbeWriter::new(max_chunk~ : Int32 = 2147483647) -> ProbeWriter {
  { data: [], max_chunk, calls: 0, flushes: 0, }
}

///|
impl Write for ProbeWriter with fn write(self, src, offset, length) {
  self.calls += 1
  let count = Int32::min(length, self.max_chunk)
  for i in 0..<count {
    self.data.push(src[offset + i])
  }
  count
}

///|
impl Write for ProbeWriter with fn flush(self) {
  self.flushes += 1
}

///|
struct FailingWriter {
  data : Array[Byte]
  mut remaining_before_error : Int32
}

///|
impl Write for FailingWriter with fn write(self, src, offset, length) {
  if self.remaining_before_error == 0 {
    raise @io.io_error(
      Backend,
      "write",
      context="injected",
      message="injected failure",
    )
  }
  let count = Int32::min(length, self.remaining_before_error)
  for i in 0..<count {
    self.data.push(src[offset + i])
  }
  self.remaining_before_error -= count
  count
}

///|
impl Write for FailingWriter with fn flush(_self) {
  ()
}

///|
struct ProgressErrorWriter {
  data : Array[Byte]
  mut failed : Bool
}

///|
struct InterruptOnceReader {
  data : Bytes
  mut position : Int32
  mut interrupted : Bool
}

///|
impl Read for InterruptOnceReader with fn read(self, dst, offset, length) {
  if !self.interrupted {
    self.interrupted = true
    raise @io.io_error(Interrupted, "read", message="injected interrupt")
  }
  let count = Int32::min(length, self.data.length() - self.position)
  for i in 0..<count {
    dst[offset + i] = self.data[self.position + i]
  }
  self.position += count
  count
}

///|
struct InterruptOnceWriter {
  data : Array[Byte]
  mut interrupted : Bool
}

///|
impl Write for InterruptOnceWriter with fn write(self, src, offset, length) {
  if !self.interrupted {
    self.interrupted = true
    raise @io.io_error(Interrupted, "write", message="injected interrupt")
  }
  for i in 0..<length {
    self.data.push(src[offset + i])
  }
  length
}

///|
impl Write for InterruptOnceWriter with fn flush(_self) {
  ()
}

///|
impl Write for ProgressErrorWriter with fn write(self, src, offset, length) {
  if !self.failed && length > 0 {
    self.data.push(src[offset])
    self.failed = true
    raise @io.io_error(
      Backend,
      "write",
      context="injected-progress",
      progress=1,
      message="failed after one byte",
    )
  }
  for i in 0..<length {
    self.data.push(src[offset + i])
  }
  length
}

///|
impl Write for ProgressErrorWriter with fn flush(_self) {
  ()
}

///|
enum InvalidRead {
  InvalidRead
}

///|
impl Read for InvalidRead with fn read(_self, _dst, _offset, _length) {
  -1
}

///|
enum InvalidWrite {
  InvalidWrite
  ZeroWrite
}

///|
impl Write for InvalidWrite with fn write(self, _src, _offset, _length) {
  match self {
    InvalidWrite => -1
    ZeroWrite => 0
  }
}

///|
impl Write for InvalidWrite with fn flush(_self) {
  ()
}

///|
enum ErrorRead {
  ErrorRead
}

///|
enum InterruptedWithProgressReader {
  InterruptedWithProgressReader
}

///|
enum ProbeFailure {
  ProbeInterrupt
  ProbeProgress
  ProbeError
}

///|
struct ProbeFailureReader {
  data : Bytes
  mut position : Int32
  failure : ProbeFailure
  mut raised : Bool
}

///|
impl Read for ProbeFailureReader with fn read(self, dst, offset, length) {
  if self.position < self.data.length() {
    let count = Int32::min(length, self.data.length() - self.position)
    for i in 0..<count {
      dst[offset + i] = self.data[self.position + i]
    }
    self.position += count
    return count
  }
  if !self.raised {
    self.raised = true
    match self.failure {
      ProbeInterrupt => raise @io.io_error(Interrupted, "probe")
      ProbeProgress => raise @io.io_error(Interrupted, "probe", progress=1)
      ProbeError => raise @io.io_error(Backend, "probe")
    }
  }
  0
}

///|
impl Read for InterruptedWithProgressReader with fn read(
  _self,
  _dst,
  _offset,
  _length,
) {
  raise @io.io_error(Interrupted, "read", progress=1)
}

///|
enum InterruptedWithProgressWriter {
  InterruptedWithProgressWriter
}

///|
impl Write for InterruptedWithProgressWriter with fn write(
  _self,
  _src,
  _offset,
  _length,
) {
  raise @io.io_error(Interrupted, "write", progress=1)
}

///|
impl Write for InterruptedWithProgressWriter with fn flush(_self) {
  ()
}

///|
impl Read for ErrorRead with fn read(_self, _dst, _offset, _length) {
  raise @io.io_error(Backend, "read", message="injected read error")
}

///|
test "Read::read_exact handles ordinary short reads" {
  let reader = ProbeReader::new(b"abcdef", max_chunk=2)
  let dst = Array::make(6, (0).to_byte())
  @io.Read::read_exact(reader, dst.mut_view())
  inspect(Bytes::from_array(dst[:]), content="b\"abcdef\"")
  assert_eq(reader.calls, 3)
}

///|
test "Read::read_fixed default path preserves offsets and validates ranges" {
  let reader = @io.MemoryReader::new(b"abc")
  let destination = FixedArray::make(5, b'-')
  assert_eq(@io.Read::read_fixed(reader, destination, 1, 3), 3)
  assert_eq(destination.unsafe_reinterpret_as_bytes(), b"-abc-")
  let invalid = capture_io_result(() => {
    @io.Read::read_fixed(reader, destination, -1, 1)
  })
  match invalid {
    Err(error) => assert_eq(error.kind(), InvalidInput)
    Ok(_) => fail("expected InvalidInput")
  }
}

///|
test "Read::read_exact reports partial progress at EOF" {
  let reader = @io.MemoryReader::new(b"abc", max_chunk=2)
  let dst = Array::make(5, (0).to_byte())
  let result = capture_io_result(() => {
    @io.Read::read_exact(reader, dst.mut_view())
  })
  match result {
    Err(error) => {
      assert_eq(error.kind(), UnexpectedEof)
      assert_eq(error.progress(), 3)
    }
    Ok(_) => fail("expected UnexpectedEof")
  }
}

///|
test "Write::write_all handles ordinary short writes" {
  let writer = ProbeWriter::new(max_chunk=2)
  @io.Write::write_all(writer, [b'a', b'b', b'c', b'd', b'e'][:])
  inspect(Bytes::from_array(writer.data[:]), content="b\"abcde\"")
  assert_eq(writer.calls, 3)
}

///|
test "exact read and write retry interrupted operations" {
  let reader : InterruptOnceReader = {
    data: b"retry",
    position: 0,
    interrupted: false,
  }
  let destination = Array::make(5, (0).to_byte())
  @io.Read::read_exact(reader, destination.mut_view())
  inspect(Bytes::from_array(destination[:]), content="b\"retry\"")
  let writer : InterruptOnceWriter = { data: [], interrupted: false, }
  @io.Write::write_all(writer, destination[:])
  inspect(Bytes::from_array(writer.data[:]), content="b\"retry\"")
}

///|
test "vectored helpers preserve ordering across short backends" {
  let reader = @io.MemoryReader::new(b"abcdef", max_chunk=2)
  let first = Array::make(2, (0).to_byte())
  let second = Array::make(4, (0).to_byte())
  let destinations = [first.mut_view(), second.mut_view()]
  @io.read_exact_vectored(reader, destinations[:])
  assert_eq(first, [b'a', b'b'])
  assert_eq(second, [b'c', b'd', b'e', b'f'])

  let writer = @io.MemoryWriter::new(max_chunk=1)
  let sources = [[b'a', b'b'][:], [b'c', b'd', b'e', b'f'][:]]
  @io.write_all_vectored(writer, sources[:])
  inspect(writer.to_bytes(), content="b\"abcdef\"")
}

///|
test "BufReader fill_buf and consume support allocation-free parsing" {
  let source = @io.MemoryReader::new(b"alpha,beta", max_chunk=3)
  let reader = @io.BufReader::new(source, capacity=4)
  assert_eq(reader.capacity(), 4)
  assert_eq(@io.BufRead::fill_buf(reader).to_owned(), [b'a', b'l', b'p'])
  @io.BufRead::consume(reader, 2)
  assert_eq(@io.BufRead::fill_buf(reader).to_owned(), [b'p'])
  let output : Array[Byte] = []
  ignore(@io.BufRead::read_until(reader, b',', output))
  inspect(Bytes::from_array(output[:]), content="b\"pha,\"")
}

///|
test "BufReader bypasses an empty internal buffer for large reads" {
  let source = ProbeReader::new(b"abcdefgh")
  let reader = @io.BufReader::new(source, capacity=4)
  let dst = Array::make(8, (0).to_byte())
  assert_eq(@io.Read::read_array(reader, dst.mut_view()), 8)
  assert_eq(source.calls, 1)
  inspect(Bytes::from_array(dst[:]), content="b\"abcdefgh\"")
}

///|
test "BufWriter coalesces small writes and bypasses large writes" {
  let sink = ProbeWriter::new()
  let writer = @io.BufWriter::new(sink, capacity=4)
  assert_eq(@io.Write::write_array(writer, [b'a', b'b'][:]), 2)
  assert_eq(writer.buffered_len(), 2)
  @io.Write::flush(writer)
  assert_eq(sink.calls, 1)
  assert_eq(@io.Write::write_array(writer, [b'c', b'd', b'e', b'f'][:]), 4)
  assert_eq(sink.calls, 2)
  inspect(Bytes::from_array(sink.data[:]), content="b\"abcdef\"")
}

///|
test "BufWriter drains a full buffer before a capacity-sized short write" {
  let sink = @io.MemoryWriter::new(max_chunk=2)
  let writer = @io.BufWriter::new(sink, capacity=4)
  assert_eq(@io.Write::write(writer, b"ab", 0, 2), 2)
  assert_eq(@io.Write::write(writer, b"cd", 0, 2), 2)
  assert_eq(writer.buffered_len(), 4)
  assert_eq(sink.to_bytes(), b"")
  assert_eq(@io.Write::write(writer, b"_efgh_", 1, 4), 2)
  assert_eq(writer.buffered_len(), 0)
  assert_eq(sink.to_bytes(), b"abcdef")
}

///|
test "BufWriter preserves unwritten tail after a later short-write error" {
  let sink : FailingWriter = { data: [], remaining_before_error: 1, }
  let writer = @io.BufWriter::new(sink, capacity=4)
  ignore(@io.Write::write_array(writer, [b'a', b'b', b'c'][:]))
  let result = capture_io_result(() => @io.Write::flush(writer))
  match result {
    Err(error) => assert_eq(error.progress(), 1)
    Ok(_) => fail("expected injected write failure")
  }
  let (inner, pending) = writer.into_parts()
  inspect(Bytes::from_array(inner.data[:]), content="b\"a\"")
  inspect(pending.to_bytes(), content="b\"bc\"")
}

///|
test "BufWriter finish returns a recoverable structured failure" {
  let sink : FailingWriter = { data: [], remaining_before_error: 0, }
  let writer = @io.BufWriter::new(sink, capacity=4)
  ignore(@io.Write::write_array(writer, [b'x'][:]))
  let result = writer.finish()
  match result {
    Err(failure) => {
      assert_eq(failure.error().kind(), Backend)
      let recovered = failure.into_inner()
      assert_eq(recovered.buffered_len(), 1)
    }
    Ok(_) => fail("expected recoverable finish failure")
  }
}

///|
test "BufWriter rejects backend progress attached to an error" {
  let sink : ProgressErrorWriter = { data: [], failed: false, }
  let writer = @io.BufWriter::new(sink, capacity=4)
  ignore(@io.Write::write_array(writer, [b'a', b'b', b'c'][:]))
  let result = capture_io_result(() => @io.Write::flush(writer))
  match result {
    Err(error) => assert_eq(error.kind(), ContractViolation)
    Ok(_) => fail("expected injected progress failure")
  }
  let (inner, pending) = writer.into_parts()
  inspect(Bytes::from_array(inner.data[:]), content="b\"a\"")
  inspect(pending.to_bytes(), content="b\"abc\"")
}

///|
test "read_to_end appends to existing caller storage" {
  let reader = @io.MemoryReader::new(b"payload", max_chunk=2)
  let output = [b'>']
  assert_eq(@io.read_to_end(reader, output), 7)
  inspect(Bytes::from_array(output[:]), content="b\">payload\"")
}

///|
test "shared accumulation preserves ownership and materializes a subrange" {
  let shared = @io.read_to_shared_bytes(
    @io.MemoryReader::new(b"payload", max_chunk=2),
    initial_capacity=8,
  )
  assert_eq(shared.to_bytes(), b"payload")
  let clone = shared.clone()
  assert_true(
    physical_equal(shared.as_bytes_view().data(), clone.as_bytes_view().data()),
  )
  let materialized = shared.slice(1, 4).to_bytes()
  assert_eq(materialized, b"ayl")
  assert_false(physical_equal(shared.as_bytes_view().data(), materialized))

  let grown = @io.read_to_shared_bytes(
    @io.MemoryReader::new(b"abcdefghij", max_chunk=3),
    initial_capacity=2,
  )
  assert_eq(grown.to_bytes(), b"abcdefghij")
  let interrupted : InterruptOnceReader = {
    data: b"retry",
    position: 0,
    interrupted: false,
  }
  assert_eq(
    @io.read_to_shared_bytes(interrupted, initial_capacity=6).to_bytes(),
    b"retry",
  )
  assert_true(
    capture_io_result(() => {
      ignore(
        @io.read_to_shared_bytes(
          InterruptedWithProgressReader::InterruptedWithProgressReader,
        ),
      )
    })
    is Err(_),
  )
  assert_true(
    capture_io_result(() => {
      ignore(
        @io.read_to_shared_bytes(@io.MemoryReader::new(b""), initial_capacity=0),
      )
    })
    is Err(_),
  )
  let interrupted_probe = ProbeFailureReader::{
    data: b"abcd",
    position: 0,
    failure: ProbeInterrupt,
    raised: false,
  }
  assert_eq(
    @io.read_to_shared_bytes(interrupted_probe, initial_capacity=4).to_bytes(),
    b"abcd",
  )
  let probe_error = ProbeFailureReader::{
    data: b"abcd",
    position: 0,
    failure: ProbeError,
    raised: false,
  }
  assert_true(
    capture_io_result(() => {
      @io.read_to_shared_bytes(probe_error, initial_capacity=4)
    })
    is Err(_),
  )
  let probe_progress = ProbeFailureReader::{
    data: b"abcd",
    position: 0,
    failure: ProbeProgress,
    raised: false,
  }
  assert_true(
    capture_io_result(() => {
      @io.read_to_shared_bytes(probe_progress, initial_capacity=4)
    })
    is Err(_),
  )
  assert_true(
    capture_io_result(() => @io.read_to_shared_bytes(ErrorRead::ErrorRead))
    is Err(_),
  )
}

///|
test "shared writes preserve ranges and retry short interrupted progress" {
  let backing = @buffer.SharedBytes::from_array(
    [b'x', b'x', b'-', b's', b'h', b'a', b'r', b'e', b'd', b'-', b'y'][:],
  )
  let source = backing.slice(2, 10)
  let one = @io.MemoryWriter::new(max_chunk=2)
  assert_eq(@io.write_shared(one, source, offset=1, len=6), 2)
  assert_eq(one.to_bytes(), b"sh")

  let short = @io.MemoryWriter::new(max_chunk=2)
  @io.write_all_shared(short, source, offset=1, len=6)
  assert_eq(short.to_bytes(), b"shared")

  let interrupted : InterruptOnceWriter = { data: [], interrupted: false, }
  @io.write_all_shared(interrupted, source, offset=1, len=6)
  assert_eq(Bytes::from_array(interrupted.data[:]), b"shared")
  assert_true(
    capture_io_result(() => {
      @io.write_all_shared(InvalidWrite::ZeroWrite, source, offset=1, len=1)
    })
    is Err(_),
  )
  assert_true(
    capture_io_result(() => {
      @io.write_all_shared(
        InterruptedWithProgressWriter::InterruptedWithProgressWriter,
        source,
        offset=1,
        len=1,
      )
    })
    is Err(_),
  )
  assert_true(
    capture_io_result(() => @io.write_all_shared(short, source, offset=9, len=0))
    is Err(_),
  )
  assert_true(
    capture_io_result(() => @io.write_shared(short, source, offset=9, len=0))
    is Err(_),
  )
  let failing : FailingWriter = { data: [], remaining_before_error: 2, }
  match capture_io_result(() => @io.write_all_shared(failing, source)) {
    Err(error) => assert_eq(error.progress(), 2)
    Ok(_) => fail("expected injected write failure")
  }
}

///|
test "buffered adapters and memory fixtures retain shared snapshots" {
  let source = @buffer.SharedBytes::from_array(
    [b'a', b'b', b'c', b'd', b'e', b'f'][:],
  )
  let memory_reader = @io.MemoryReader::from_shared(source, max_chunk=2)
  let round_trip = @io.read_to_shared_bytes(memory_reader, initial_capacity=7)
  assert_eq(round_trip.to_bytes(), b"abcdef")
  assert_eq(memory_reader.remaining(), 0)
  assert_true(
    physical_equal(
      round_trip.as_bytes_view().data(),
      source.as_bytes_view().data(),
    ),
  )
  assert_true(
    capture_io_result(() => @io.MemoryReader::from_shared(source, max_chunk=0))
    is Err(_),
  )

  let buffered = @io.BufReader::new(
    @io.MemoryReader::from_shared(source),
    capacity=4,
  )
  assert_eq(@io.BufRead::fill_buf(buffered), [b'a', b'b', b'c', b'd'])
  @io.BufRead::consume(buffered, 1)
  let (_, unread) = buffered.into_shared_parts()
  assert_eq(unread.to_bytes(), b"bcd")

  let memory_writer = @io.MemoryWriter::new(max_chunk=2)
  @io.write_all_shared(memory_writer, source)
  let snapshot = memory_writer.to_shared_bytes()
  assert_true(
    physical_equal(
      snapshot.as_bytes_view().data(),
      source.as_bytes_view().data(),
    ),
  )
  ignore(@io.Write::write(memory_writer, b"!", 0, 1))
  assert_eq(snapshot.to_bytes(), b"abcdef")
  assert_eq(memory_writer.to_bytes(), b"abcdef!")

  let mutable = @buffer.BytesMut::new()
  let adapted = @io.BufMutWriterAdapter::new(mutable)
  @io.write_all_shared(adapted, source, offset=1, len=4)
  assert_eq(adapted.into_shared_bytes().to_bytes(), b"bcde")
}

///|
test "structured errors retain portable and platform context" {
  let error = @io.io_error(
    PermissionDenied,
    "open",
    context="fixture",
    path="/denied",
    raw_code=13,
    message="permission denied",
  )
  assert_eq(error.kind(), PermissionDenied)
  assert_eq(error.operation(), "open")
  assert_eq(error.context(), "fixture")
  assert_eq(error.path(), "/denied")
  assert_eq(error.raw_code(), 13)
  assert_eq(error.message(), "permission denied")
}

///|
test "read_to_string and read_line validate UTF-8" {
  let reader = @io.MemoryReader::new(b"MoonBit 月", max_chunk=2)
  inspect(@io.read_to_string(reader), content="MoonBit 月")
  let buffered = @io.BufReader::new(
    @io.MemoryReader::new(b"alpha\nbeta", max_chunk=2),
    capacity=3,
  )
  let line = StringBuilder()
  assert_eq(@io.BufRead::read_line(buffered, line), 6)
  inspect(line.to_string(), content="alpha\n")
  let invalid = @io.MemoryReader::new(b"\xFF")
  let result = capture_io_result(() => @io.read_to_string(invalid))
  match result {
    Err(error) => assert_eq(error.kind(), InvalidData)
    Ok(_) => fail("expected invalid UTF-8")
  }
}

///|
test "Cursor implements read write and seek" {
  let cursor = @io.Cursor::new([b'a', b'b', b'c'][:])
  assert_eq(@io.Seek::seek(cursor, Start(1L)), 1L)
  @io.Write::write_all(cursor, [b'Z'][:])
  assert_eq(@io.Seek::stream_position(cursor), 2L)
  @io.Seek::rewind(cursor)
  let output = Array::make(3, (0).to_byte())
  @io.Read::read_exact(cursor, output.mut_view())
  inspect(Bytes::from_array(output[:]), content="b\"aZc\"")
}

///|
test "BufReader seeking accounts for unread prefetched bytes" {
  let cursor = @io.Cursor::new([b'a', b'b', b'c', b'd', b'e'][:])
  let reader = @io.BufReader::new(cursor, capacity=4)
  assert_eq(@io.BufRead::fill_buf(reader), [b'a', b'b', b'c', b'd'])
  @io.BufRead::consume(reader, 1)
  assert_eq(@io.Seek::stream_position(reader), 1L)
  assert_eq(@io.Seek::seek(reader, Current(1L)), 2L)
  let byte = Array::make(1, (0).to_byte())
  assert_eq(@io.Read::read_array(reader, byte.mut_view()), 1)
  assert_eq(byte[0], b'c')
}

///|
test "BufWriter flushes before seek and finish" {
  let cursor = @io.Cursor::new([][:])
  let writer = @io.BufWriter::new(cursor, capacity=4)
  ignore(@io.Write::write_array(writer, [b'a', b'b', b'c'][:]))
  assert_eq(@io.Seek::seek(writer, Start(1L)), 1L)
  ignore(@io.Write::write_array(writer, [b'Z'][:]))
  let inner = writer.finish().unwrap()
  inspect(inner.to_bytes(), content="b\"aZc\"")
}

///|
test "Take Chain Empty and Repeat compose through Read" {
  let chain = @io.Chain::new(
    @io.MemoryReader::new(b"ab"),
    @io.MemoryReader::new(b"cd"),
  )
  let limited = @io.Take::new(chain, 3L)
  let output : Array[Byte] = []
  assert_eq(@io.read_to_end(limited, output), 3)
  inspect(Bytes::from_array(output[:]), content="b\"abc\"")
  let empty = @io.Empty::new()
  assert_eq(
    @io.Read::read_array(empty, Array::make(1, (0).to_byte()).mut_view()),
    0,
  )
  let repeated = @io.Repeat::new(b'x')
  let repeated_output = Array::make(4, (0).to_byte())
  assert_eq(@io.Read::read_array(repeated, repeated_output.mut_view()), 4)
  inspect(Bytes::from_array(repeated_output[:]), content="b\"xxxx\"")
}

///|
test "LineWriter flushes complete lines and retains an incomplete tail" {
  let sink = @io.MemoryWriter::new()
  let writer = @io.LineWriter::new(sink)
  assert_eq(@io.Write::write_array(writer, [b'a', b'\n', b'b'][:]), 3)
  inspect(sink.to_bytes(), content="b\"a\\x0a\"")
  let (inner, pending) = writer.into_parts()
  inspect(inner.to_bytes(), content="b\"a\\x0a\"")
  inspect(pending, content="b\"b\"")
}

///|
test "sync boundary branches cover buffered reads, EOF, and invalid contracts" {
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"abcd"), capacity=4)
  assert_eq(@io.BufRead::fill_buf(reader).to_owned(), [b'a', b'b', b'c', b'd'])
  let one = Array::make(1, (0).to_byte())
  assert_eq(@io.Read::read_array(reader, one.mut_view()), 1)
  assert_eq(one[0], b'a')
  @io.BufRead::consume(reader, 3)
  assert_eq(@io.BufRead::fill_buf(reader), [])
  assert_eq(@io.BufRead::fill_buf(reader), [])
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(reader, -1)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(reader, 1)) is Err(_),
    true,
  )

  let seek_reader = @io.BufReader::new(
    @io.Cursor::new([b'a', b'b', b'c'][:]),
    capacity=2,
  )
  assert_eq(@io.Seek::seek(seek_reader, Start(1L)), 1L)
  let (_, unread) = seek_reader.into_parts()
  assert_eq(unread, [])

  assert_eq(
    capture_io_result(() => @io.MemoryReader::new(b"x", max_chunk=0)) is Err(_),
    true,
  )
  let writer = ProbeWriter::new()
  assert_eq(
    capture_io_result(() => @io.MemoryWriter::new(max_chunk=0)) is Err(_),
    true,
  )
  assert_eq(writer.flushes, 0)
  @io.Write::flush(writer)
  assert_eq(writer.flushes, 1)

  assert_eq(
    capture_io_result(() => {
      @io.Read::read_exact(
        InvalidRead::InvalidRead,
        Array::make(1, (0).to_byte()).mut_view(),
      )
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.read_to_end(InvalidRead::InvalidRead, []))
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      @io.Write::write_all(InvalidWrite::InvalidWrite, [b'x'][:])
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      @io.Write::write_all(InvalidWrite::ZeroWrite, [b'x'][:])
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.read_to_end(ErrorRead::ErrorRead, [])) is Err(_),
    true,
  )
}

///|
test "LineWriter propagates and retains pending errors" {
  let failing : FailingWriter = { data: [], remaining_before_error: 0, }
  let writer = @io.LineWriter::new(failing)
  ignore(@io.Write::write_array(writer, [b'a', b'\n'][:]))
  assert_eq(
    capture_io_result(() => @io.Write::write_array(writer, [b'b'][:])) is Err(_),
    true,
  )
  assert_eq(capture_io_result(() => @io.Write::flush(writer)) is Err(_), true)

  let sink = @io.MemoryWriter::new()
  let writer = @io.LineWriter::new(sink)
  ignore(@io.Write::write_array(writer, [b'x', b'\n'][:]))
  @io.Write::flush(writer)
  assert_eq(sink.to_bytes(), b"x\n")
  ignore(@io.Write::write_array(writer, [][:]))
}

///|
test "BufWriter handles zero writes and flushes before refilling" {
  let zero = @io.BufWriter::new(InvalidWrite::ZeroWrite, capacity=2)
  ignore(@io.Write::write_array(zero, [b'x'][:]))
  assert_eq(capture_io_result(() => @io.Write::flush(zero)) is Err(_), true)

  let sink = @io.MemoryWriter::new(max_chunk=1)
  let writer = @io.BufWriter::new(sink, capacity=3)
  ignore(@io.Write::write_array(writer, [b'a', b'b'][:]))
  @io.Write::write_all(writer, [b'c', b'd', b'e', b'f'][:])
  @io.Write::flush(writer)
  assert_eq(writer.get_ref().to_bytes(), b"abcdef")
}

///|
test "read_line reports invalid UTF-8 and vectored errors keep progress" {
  let buffered = @io.BufReader::new(
    @io.MemoryReader::new(Bytes::from_array([0xFF, b'\n'])),
    capacity=2,
  )
  let line = StringBuilder()
  assert_eq(
    capture_io_result(() => @io.BufRead::read_line(buffered, line)) is Err(_),
    true,
  )
  let reader = ErrorRead::ErrorRead
  let first = Array::make(1, (0).to_byte())
  assert_eq(
    capture_io_result(() => {
      @io.read_exact_vectored(reader, [first.mut_view()][:])
    })
    is Err(_),
    true,
  )
  let writer = FailingWriter::{ data: [], remaining_before_error: 0, }
  let source : Array[ArrayView[Byte]] = [[b'x'][:]]
  assert_eq(
    capture_io_result(() => @io.write_all_vectored(writer, source[:])) is Err(_),
    true,
  )
}

///|
test "Cursor, Empty, and Take expose bounds and ownership helpers" {
  let cursor = @io.Cursor::new([b'a', b'b'][:])
  assert_eq(cursor.len(), 2)
  assert_eq(cursor.position(), 0L)
  assert_eq(@io.BufRead::fill_buf(cursor), [b'a', b'b'])
  @io.BufRead::consume(cursor, 1)
  assert_eq(cursor.position(), 1L)
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(cursor, 2)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Seek::seek(cursor, End(-3L))) is Err(_),
    true,
  )
  @io.Write::write_all(cursor, [b'X', b'Y'][:])
  assert_eq(cursor.to_bytes(), b"aXY")
  assert_eq(
    capture_io_result(() => @io.Seek::seek(cursor, Start(-1L))) is Err(_),
    true,
  )

  let empty = @io.Empty::new()
  assert_eq(@io.BufRead::fill_buf(empty), [])
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(empty, 1)) is Err(_),
    true,
  )

  let limited = @io.Take::new(@io.MemoryReader::new(b"abcd"), 2L)
  assert_eq(limited.remaining(), 2L)
  let dst = Array::make(1, (0).to_byte())
  assert_eq(@io.Read::read_array(limited, dst.mut_view()), 1)
  let inner = limited.into_inner()
  ignore(inner)
  assert_eq(
    capture_io_result(() => @io.Take::new(@io.MemoryReader::new(b"x"), -1L))
    is Err(_),
    true,
  )
}

///|
test "BufReader and BufWriter validate construction and expose parts" {
  let source = @io.MemoryReader::new(b"x")
  assert_eq(
    capture_io_result(() => @io.BufReader::new(source, capacity=0)) is Err(_),
    true,
  )
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"x"), capacity=2)
  let empty_dst = Array::make(0, (0).to_byte())
  assert_eq(@io.Read::read_array(reader, empty_dst.mut_view()), 0)
  assert_eq(@io.BufReader::get_ref(reader).remaining(), 1)
  assert_eq(@io.BufReader::get_mut(reader).remaining(), 1)
  let one = Array::make(1, (0).to_byte())
  @io.Read::read_exact(reader, one.mut_view())
  assert_eq(@io.BufRead::fill_buf(reader), [])
  assert_eq(@io.BufReader::into_inner(reader).remaining(), 0)

  let sink = @io.MemoryWriter::new()
  assert_eq(
    capture_io_result(() => @io.BufWriter::new(sink, capacity=0)) is Err(_),
    true,
  )
  let inner = ProbeWriter::new()
  let writer = @io.BufWriter::new(inner, capacity=2)
  assert_eq(writer.capacity(), 2)
  assert_eq(writer.get_ref().calls, 0)
  assert_eq(writer.get_mut().calls, 0)
  assert_eq(@io.Write::write_array(writer, [][:]), 0)
  assert_eq(inner.calls, 0)
  let seek_writer = @io.BufWriter::new(@io.Cursor::new([][:]), capacity=2)
  ignore(@io.Write::write_array(seek_writer, [b'a', b'b'][:]))
  assert_eq(@io.Seek::stream_position(seek_writer), 2L)
}

///|
test "default vectored and error helpers preserve contracts" {
  let reader = @io.MemoryReader::new(b"abc")
  let first = FixedArray::make(0, (0).to_byte())
  let second = FixedArray::make(2, (0).to_byte())
  assert_eq(
    @io.Read::read_vectored(
      reader,
      [@io.IoSliceMut::new(first, 0, 0), @io.IoSliceMut::new(second, 0, 2)][:],
    ),
    2,
  )
  assert_eq(@io.Read::is_read_vectored(reader), false)
  let writer = @io.MemoryWriter::new()
  let sources = [@io.IoSlice::new(b"", 0, 0), @io.IoSlice::new(b"a", 0, 1)]
  assert_eq(@io.Write::write_vectored(writer, sources[:]), 1)
  assert_eq(@io.Write::is_write_vectored(writer), false)
  assert_eq(error_is_interrupted(), true)
  let wide = @io.io_error(Backend, "test", progress=2147483647L).add_progress(
    10L,
  )
  assert_eq(wide.progress(), 2147483657L)
  assert_eq(
    wide.add_progress(9223372036854775807L).progress(),
    9223372036854775807L,
  )
}

///|
test "IoSlice validation and BufReader convenience APIs" {
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"a\nb\n"), capacity=2)
  assert_eq(@io.BufReader::peek(reader, 1).to_owned(), [b'a'])
  assert_eq(@io.BufRead::skip_until(reader, b'\n'), 2)
  let lines = reader.lines()
  assert_eq(lines.next(), Some("b"))
  assert_eq(lines.next(), None)
  let invalid = capture_io_result(() => @io.IoSlice::new(b"x", 2, 0))
  assert_eq(invalid is Err(_), true)
  let destination = FixedArray::make(1, (0).to_byte())
  let invalid_mut = capture_io_result(() => {
    @io.IoSliceMut::new(destination, 0, 2)
  })
  assert_eq(invalid_mut is Err(_), true)
}

///|
test "memory pipe connects reader and writer endpoints" {
  let (reader, writer) = @io.MemoryPipe::new()
  ignore(@io.Write::write_array(writer, [b'p', b'i', b'n', b'g'][:]))
  let output = Array::make(4, (0).to_byte())
  @io.Read::read_exact(reader, output.mut_view())
  assert_eq(output, [b'p', b'i', b'n', b'g'])
  @io.Close::close(writer)
  assert_true(@io.Close::is_closed(writer))
}

///|
test "BufStream and Sink compose independent buffered halves" {
  let stream = @io.BufStream::new(
    @io.MemoryReader::new(b"in"),
    @io.MemoryWriter::new(),
    capacity=2,
  )
  let input = Array::make(2, (0).to_byte())
  assert_eq(@io.BufRead::fill_buf(stream).to_owned(), [b'i', b'n'])
  @io.BufRead::consume(stream, 1)
  assert_eq(@io.Read::read_array(stream, input.mut_view(end=1)), 1)
  assert_eq(input[0], b'n')
  ignore(@io.Write::write_array(stream, [b'o', b'k'][:]))
  @io.Write::flush(stream)

  let sink = @io.BufWriter::new(@io.MemoryWriter::new(), capacity=2)
  @io.Sink::send(sink, b"sink", 0, 4)
  @io.Sink::close(sink)
  assert_eq(sink.buffered_len(), 0)
}

///|
test "adapter primary ranges reject invalid input" {
  let cursor = @io.Cursor::new([b'x'][:])
  let destination = FixedArray::make(1, (0).to_byte())
  assert_eq(
    capture_io_result(() => {
      ignore(@io.Read::read(@io.MemoryReader::new(b"x"), destination, 2, 1))
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      ignore(@io.Write::write(@io.MemoryWriter::new(), b"x", 2, 1))
    })
    is Err(_),
    true,
  )
  let invalid_buffered = @io.BufWriter::new(@io.MemoryWriter::new())
  assert_eq(
    capture_io_result(() => {
      ignore(@io.Write::write(invalid_buffered, b"x", 2, 1))
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Read::read(cursor, destination, 2, 1)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Write::write(cursor, b"x", 2, 1)) is Err(_),
    true,
  )
  let repeated = @io.Repeat::new(b'r')
  assert_eq(
    capture_io_result(() => @io.Read::read(repeated, destination, -1, 1))
    is Err(_),
    true,
  )
  let limited = @io.Take::new(@io.MemoryReader::new(b"x"), 1L)
  assert_eq(
    capture_io_result(() => @io.Read::read(limited, destination, 2, 1))
    is Err(_),
    true,
  )
  let offset_limited = @io.Take::new(@io.MemoryReader::new(b"abcd"), 4L)
  let offset_destination = FixedArray::make(6, b'-')
  assert_eq(@io.Read::read(offset_limited, offset_destination, 2, 2), 2)
  assert_eq(offset_destination.unsafe_reinterpret_as_bytes(), b"--ab--")
  let line_writer = @io.LineWriter::new(@io.MemoryWriter::new())
  assert_eq(
    capture_io_result(() => @io.Write::write(line_writer, b"x", 2, 1)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Sink::send(invalid_buffered, b"x", 2, 1))
    is Err(_),
    true,
  )
}

///|
test "BufReader buffer split and relative seek helpers" {
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"a,b"), capacity=2)
  assert_eq(reader.peek(1).to_owned(), [b'a'])
  assert_eq(reader.buffer().to_owned(), [b'a', b','])
  let split = reader.split(b',')
  assert_eq(split.next(), Some(b"a"))
  assert_eq(split.next(), Some(b"b"))
  assert_eq(split.next(), None)
  assert_true(
    try {
      ignore(reader.peek(-1))
      false
    } catch {
      _ => true
    },
  )

  let seekable = @io.BufReader::new(
    @io.Cursor::new([b'a', b'b', b'c'][:]),
    capacity=2,
  )
  ignore(@io.BufRead::fill_buf(seekable))
  seekable.seek_relative(1L)
  assert_eq(@io.Seek::stream_position(seekable), 1L)
  let destination = FixedArray::make(1, (0).to_byte())
  assert_true(
    try {
      ignore(@io.Read::read(seekable, destination, 2, 1))
      false
    } catch {
      _ => true
    },
  )
}

///|
test "lazy cursors and buffer adapters preserve progress" {
  let reader = @io.BufReader::new(
    @io.MemoryReader::new(b"one\r\ntwo\n"),
    capacity=3,
  )
  assert_true(@io.BufRead::has_data_left(reader))
  let lines = reader.lines()
  assert_eq(lines.next(), Some("one"))
  assert_eq(lines.next(), Some("two"))
  assert_eq(lines.next(), None)

  let source = @buffer.BufChain::new(
    @buffer.SharedBytes::from_array([b'a', b'b'][:]).cursor(),
    @buffer.SharedBytes::from_array([b'c'][:]).cursor(),
  )
  let adapted = @io.BufReaderAdapter::new(source)
  let destination = Array::make(3, (0).to_byte())
  @io.Read::read_exact(adapted, destination.mut_view())
  assert_eq(destination, [b'a', b'b', b'c'])
  assert_eq(@io.BufRead::has_data_left(adapted), false)

  let mutable = @buffer.BytesMut::new(max_capacity=3)
  let writer = @io.BufMutWriterAdapter::new(mutable)
  @io.Write::write_all(writer, [b'x', b'y', b'z'][:])
  assert_eq(writer.get_ref().view(), [b'x', b'y', b'z'])

  let buffered = @io.BufWriter::new(@io.MemoryWriter::new(), capacity=4)
  ignore(@io.Write::write_array(buffered, [b'p', b'q'][:]))
  assert_eq(buffered.buffer().to_owned(), [b'p', b'q'])
}

///|
fn error_is_interrupted() -> Bool {
  @io.io_error(Interrupted, "test").is_interrupted()
}

///|
test "sync failure matrix covers adapters pipes and exact progress contracts" {
  let source = @buffer.SharedBytes::from_array([b'a'][:]).cursor()
  let reader = @io.BufReaderAdapter::new(source)
  assert_eq(reader.get_ref().remaining(), 1)
  assert_eq(
    capture_io_result(() => {
      ignore(@io.Read::read(reader, FixedArray::make(1, b'-'), 2, 1))
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(reader, 2)) is Err(_),
    true,
  )
  ignore(reader.into_inner())

  let mutable = @buffer.BytesMut::new(max_capacity=1)
  let writer = @io.BufMutWriterAdapter::new(mutable)
  assert_eq(
    capture_io_result(() => @io.Write::write(writer, b"ab", 0, 2)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Write::write(writer, b"x", 2, 1)) is Err(_),
    true,
  )
  @io.Write::flush(writer)
  ignore(writer.into_inner())

  let (pipe_reader, pipe_writer) = @io.MemoryPipe::new()
  let one = FixedArray::make(1, b'-')
  assert_eq(@io.Read::read(pipe_reader, one, 0, 1), 0)
  assert_eq(@io.BufRead::fill_buf(pipe_reader), [])
  assert_eq(
    capture_io_result(() => @io.Read::read(pipe_reader, one, 2, 1)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.BufRead::consume(pipe_reader, 1)) is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => @io.Write::write(pipe_writer, b"x", 2, 1)) is Err(_),
    true,
  )
  @io.Write::flush(pipe_writer)
  @io.Close::close(pipe_reader)
  assert_true(@io.Close::is_closed(pipe_reader))
  assert_eq(
    capture_io_result(() => @io.Write::write(pipe_writer, b"x", 0, 1)) is Err(_),
    true,
  )

  assert_eq(
    capture_io_result(() => {
      @io.Read::read_exact(
        InterruptedWithProgressReader::InterruptedWithProgressReader,
        Array::make(1, b'-').mut_view(),
      )
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      @io.Write::write_all(
        InterruptedWithProgressWriter::InterruptedWithProgressWriter,
        [b'x'][:],
      )
    })
    is Err(_),
    true,
  )
  let fixed = FixedArray::make(2, b'-')
  @io.read_exact_fixed(@io.MemoryReader::new(b"ab", max_chunk=1), fixed, 0, 2)
  assert_eq(fixed.unsafe_reinterpret_as_bytes(), b"ab")
  assert_eq(
    capture_io_result(() => {
      @io.read_exact_fixed(@io.MemoryReader::new(b""), fixed, 0, 1)
    })
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      @io.read_exact_fixed(@io.MemoryReader::new(b""), fixed, 3, 1)
    })
    is Err(_),
    true,
  )
  @io.write_all_bytes(
    @io.MemoryWriter::new(max_chunk=1),
    b"abc",
    offset=1,
    len=2,
  )
  assert_eq(
    capture_io_result(() => @io.write_all_bytes(InvalidWrite::ZeroWrite, b"x"))
    is Err(_),
    true,
  )
  assert_eq(
    capture_io_result(() => {
      @io.write_all_bytes(@io.MemoryWriter::new(), b"x", offset=2)
    })
    is Err(_),
    true,
  )
}

///|
test "sync lazy cursors expose recovery and invalid UTF-8" {
  let lines = @io.BufReader::new(@io.MemoryReader::new(b"x\n"), capacity=1).lines()
  assert_eq(lines.next(), Some("x"))
  ignore(lines.into_inner())
  let invalid = @io.BufReader::new(
    @io.MemoryReader::new(Bytes::from_array([0xFF, b'\n'])),
    capacity=2,
  ).lines()
  assert_eq(capture_io_result(() => invalid.next()) is Err(_), true)
  let split = @io.BufReader::new(@io.MemoryReader::new(b"x"), capacity=1).split(
    b',',
  )
  ignore(split.into_inner())
}

///|
test "LineWriter flush commits incomplete tails and reports tail failures" {
  let sink = @io.MemoryWriter::new(max_chunk=1)
  let writer = @io.LineWriter::new(sink)
  ignore(@io.Write::write_array(writer, [b'a', b'b'][:]))
  @io.Write::flush(writer)
  assert_eq(sink.to_bytes(), b"ab")

  let failing : FailingWriter = { data: [], remaining_before_error: 0, }
  let failed = @io.LineWriter::new(failing)
  ignore(@io.Write::write_array(failed, [b'x'][:]))
  assert_eq(capture_io_result(() => @io.Write::flush(failed)) is Err(_), true)
}

///|
fn io_state_model_holds(seed : UInt32, steps : Int32) -> Bool {
  try {
    let cursor_model = Array::makei(32, i => (i % 251).to_byte())
    let cursor = @io.Cursor::new(cursor_model[:])
    let buffered_model : Array[Byte] = []
    let buffered_sink = @io.MemoryWriter::new(max_chunk=3)
    let buffered = @io.BufWriter::new(buffered_sink, capacity=7)
    let vectored_model : Array[Byte] = []
    let vectored_sink = @io.MemoryWriter::new(max_chunk=2)
    let mut state = seed
    for _ in 0..<steps {
      state = state * 1664525U + 1013904223U
      match state % 5 {
        0 => {
          let position = (state %
          (cursor_model.length() + 5).reinterpret_as_uint()).reinterpret_as_int()
          ignore(@io.Seek::seek(cursor, Start(position.to_int64())))
          let value = (state >> 8).to_byte()
          @io.Write::write_all(cursor, [value][:])
          if position == cursor_model.length() {
            cursor_model.push(value)
          } else if position > cursor_model.length() {
            cursor_model.resize(position, (0).to_byte())
            cursor_model.push(value)
          } else {
            cursor_model[position] = value
          }
        }
        1 => {
          let position = (state %
          (cursor_model.length() + 1).reinterpret_as_uint()).reinterpret_as_int()
          ignore(@io.Seek::seek(cursor, Start(position.to_int64())))
          let requested = ((state >> 12) % 5U).reinterpret_as_int()
          let output = Array::make(requested, (0).to_byte())
          let count = @io.Read::read_array(cursor, output.mut_view())
          let expected = Int32::min(requested, cursor_model.length() - position)
          if count != expected ||
            output[0:count] != cursor_model[position:position + count] {
            return false
          }
        }
        2 => {
          let length = ((state >> 16) % 4U + 1U).reinterpret_as_int()
          let source = Array::makei(length, i => {
            ((state >> (i % 3)) + i.reinterpret_as_uint()).to_byte()
          })
          @io.Write::write_all(buffered, source[:])
          for byte in source {
            buffered_model.push(byte)
          }
        }
        3 => {
          @io.Write::flush(buffered)
          if buffered_sink.to_bytes() != Bytes::from_array(buffered_model[:]) {
            return false
          }
        }
        _ => {
          let first = [(state >> 8).to_byte(), (state >> 16).to_byte()]
          let second = [(state >> 24).to_byte()]
          @io.write_all_vectored(vectored_sink, [first[:], second[:]][:])
          for byte in first {
            vectored_model.push(byte)
          }
          for byte in second {
            vectored_model.push(byte)
          }
          if vectored_sink.to_bytes() != Bytes::from_array(vectored_model[:]) {
            return false
          }
        }
      }
      if cursor.to_bytes() != Bytes::from_array(cursor_model[:]) {
        return false
      }
    }
    @io.Write::flush(buffered)
    buffered_sink.to_bytes() == Bytes::from_array(buffered_model[:])
  } catch {
    _ => false
  }
}

///|
test "fixed-seed seek vectored and BufWriter state model is replayable" {
  let seed = 0x5EED1234U
  let steps = 2000
  if !io_state_model_holds(seed, steps) {
    let mut low = 1
    let mut high = steps
    while low < high {
      let middle = low + (high - low) / 2
      if io_state_model_holds(seed, middle) {
        low = middle + 1
      } else {
        high = middle
      }
    }
    fail("I/O model failed: seed=0x5EED1234 minimal_prefix=\{low}")
  }
}

///|
test "empty reads do not advance Chain and reads past Cursor EOF stay at EOF" {
  let chain = @io.Chain::new(
    @io.MemoryReader::new(b"a"),
    @io.MemoryReader::new(b"b"),
  )
  let dst = FixedArray::make(1, b'-')
  assert_true(
    capture_io_result(() => @io.Read::read(chain, dst, 1, 1)) is Err(e) &&
    e.kind() == InvalidInput,
  )
  assert_eq(@io.Read::read(chain, dst, 0, 0), 0)
  assert_eq(@io.read_to_string(chain), "ab")
  let cursor = @io.Cursor::new([b'a'][:])
  assert_eq(@io.Seek::seek(cursor, Start(5L)), 5L)
  assert_eq(@io.Read::read(cursor, dst, 0, 1), 0)
  assert_true(@io.BufRead::fill_buf(cursor).is_empty())
  assert_eq(cursor.position(), 5L)
  assert_eq(@io.Write::write(cursor, b"", 0, 0), 0)
  ignore(@io.Seek::seek(cursor, Start(2147483647L)))
  assert_true(
    capture_io_result(() => @io.Write::write(cursor, b"x", 0, 1)) is Err(e) &&
    e.kind() == InvalidInput,
  )
  assert_eq(cursor.to_bytes(), b"a")
}

///|
test "fixed I/O retries interruptions and reports accepted bytes" {
  let source : InterruptOnceReader = {
    data: b"ab",
    position: 0,
    interrupted: false,
  }
  let dst = FixedArray::make(2, b'-')
  @io.read_exact_fixed(source, dst, 0, 2)
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b"ab")
  let sink : InterruptOnceWriter = { data: [], interrupted: false, }
  @io.write_all_bytes(sink, b"ab")
  assert_eq(Bytes::from_array(sink.data), b"ab")
  let failing : FailingWriter = { data: [], remaining_before_error: 2, }
  let progress = try {
    @io.write_all_bytes(failing, b"abc")
    -1L
  } catch {
    err => err.progress()
  }
  assert_eq(progress, 2)
}

///|
test "buffer recovery snapshots survive reuse through another reference" {
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"abcd"), capacity=2)
  ignore(@io.BufRead::fill_buf(reader))
  let (_, read) = reader.into_shared_parts()
  ignore(@io.read_to_string(reader))
  assert_eq(read.to_bytes(), b"ab")
  let writer = @io.BufWriter::new(@io.MemoryWriter::new(), capacity=4)
  @io.write_all_bytes(writer, b"ab")
  let (_, pending) = writer.into_parts()
  @io.Write::flush(writer)
  @io.write_all_bytes(writer, b"cd")
  assert_eq(pending.to_bytes(), b"ab")
}

///|
test "buffered pipe sees later writes and closes each endpoint independently" {
  let (reader, writer) = @io.MemoryPipe::new()
  let buffered = @io.BufReader::new(reader, capacity=4)
  assert_eq(@io.BufRead::fill_buf(buffered), [])
  @io.write_all_bytes(writer, b"abc")
  @io.Close::close(writer)
  assert_eq(@io.BufRead::fill_buf(buffered), [b'a', b'b', b'c'])
  assert_true(
    capture_io_result(() => @io.write_all_bytes(writer, b"x")) is Err(e) &&
    e.kind() == Closed,
  )
  @io.Close::close(reader)
  assert_true(
    capture_io_result(() => @io.BufRead::fill_buf(reader)) is Err(e) &&
    e.kind() == Closed,
  )
  let dst = FixedArray::make(1, b'-')
  assert_true(
    capture_io_result(() => @io.Read::read(reader, dst, 0, 1)) is Err(e) &&
    e.kind() == Closed,
  )
  assert_true(
    capture_io_result(() => @io.BufRead::consume(reader, 0)) is Err(e) &&
    e.kind() == Closed,
  )
}
