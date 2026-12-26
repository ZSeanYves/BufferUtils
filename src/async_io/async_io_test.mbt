///|
async test "async traits preserve exact memory and seek semantics" {
  let reader = @async_io.AsyncMemoryReader::new(b"abcdef"[:])
  let prefix = FixedArray::make(3, (0).to_byte())
  @async_io.AsyncRead::read_exact(reader, prefix)
  assert_eq(prefix.unsafe_reinterpret_as_bytes(), b"abc")
  assert_eq(@async_io.AsyncSeek::seek(reader, Current(-1L)), 2L)
  assert_eq(@async_io.read_to_end(reader), b"cdef")
  @async_io.AsyncClose::close(reader)
  assert_eq(@async_io.AsyncClose::is_closed(reader), true)

  let writer = @async_io.AsyncMemoryWriter::new()
  @async_io.write_all(writer, b"hello")
  assert_eq(writer.to_bytes(), b"hello")
}

///|
async test "typed async helpers cover signed unsigned and floating endianness" {
  let writer = @async_io.AsyncMemoryWriter::new()
  assert_eq(
    try {
      @async_io.AsyncWrite::write_i8(writer, 128)
      false
    } catch {
      error => async_error_has_kind(error, @syncio.InvalidInput)
    },
    true,
  )
  @async_io.AsyncWrite::write_u8(writer, b'\xFE')
  @async_io.AsyncWrite::write_i8(writer, -1)
  @async_io.AsyncWrite::write_i8(writer, 1)
  @async_io.AsyncWrite::write_u16_be(writer, 0x1234U.to_uint16())
  @async_io.AsyncWrite::write_u16_le(writer, 0x5678U.to_uint16())
  @async_io.AsyncWrite::write_i16_be(writer, Int16::from_int(-1234))
  @async_io.AsyncWrite::write_i16_le(writer, Int16::from_int(-2345))
  @async_io.AsyncWrite::write_u32_be(writer, 0x89ABCDEFU)
  @async_io.AsyncWrite::write_u32_le(writer, 0x76543210U)
  @async_io.AsyncWrite::write_i32_be(writer, -234567)
  @async_io.AsyncWrite::write_i32_le(writer, -123456)
  @async_io.AsyncWrite::write_f32_be(writer, 1.5)
  @async_io.AsyncWrite::write_f32_le(writer, -1.25)
  @async_io.AsyncWrite::write_u64_be(writer, 0x0123456789ABCDEFUL)
  @async_io.AsyncWrite::write_u64_le(writer, 0xFEDCBA9876543210UL)
  @async_io.AsyncWrite::write_i64_be(writer, -123456789L)
  @async_io.AsyncWrite::write_i64_le(writer, -987654321L)
  @async_io.AsyncWrite::write_f64_be(writer, -2.25)
  @async_io.AsyncWrite::write_f64_le(writer, 3.5)
  let reader = @async_io.AsyncMemoryReader::new(writer.to_bytes()[:])
  assert_eq(@async_io.AsyncRead::read_u8(reader), b'\xFE')
  assert_eq(@async_io.AsyncRead::read_i8(reader), -1)
  assert_eq(@async_io.AsyncRead::read_i8(reader), 1)
  assert_eq(@async_io.AsyncRead::read_u16_be(reader), 0x1234U.to_uint16())
  assert_eq(@async_io.AsyncRead::read_u16_le(reader), 0x5678U.to_uint16())
  assert_eq(@async_io.AsyncRead::read_i16_be(reader), Int16::from_int(-1234))
  assert_eq(@async_io.AsyncRead::read_i16_le(reader), Int16::from_int(-2345))
  assert_eq(@async_io.AsyncRead::read_u32_be(reader), 0x89ABCDEFU)
  assert_eq(@async_io.AsyncRead::read_u32_le(reader), 0x76543210U)
  assert_eq(@async_io.AsyncRead::read_i32_be(reader), -234567)
  assert_eq(@async_io.AsyncRead::read_i32_le(reader), -123456)
  assert_eq(@async_io.AsyncRead::read_f32_be(reader), 1.5)
  assert_eq(@async_io.AsyncRead::read_f32_le(reader), -1.25)
  assert_eq(@async_io.AsyncRead::read_u64_be(reader), 0x0123456789ABCDEFUL)
  assert_eq(@async_io.AsyncRead::read_u64_le(reader), 0xFEDCBA9876543210UL)
  assert_eq(@async_io.AsyncRead::read_i64_be(reader), -123456789L)
  assert_eq(@async_io.AsyncRead::read_i64_le(reader), -987654321L)
  assert_eq(@async_io.AsyncRead::read_f64_be(reader), -2.25)
  assert_eq(@async_io.AsyncRead::read_f64_le(reader), 3.5)
}

///|
async test "async cursors chain take and buffered stream remain lazy" {
  try {
    let lines = @async_io.AsyncBufReader::new(
      @async_io.AsyncMemoryReader::new(b"one\r\ntwo\n"[:]),
      capacity=3,
    ).lines()
    assert_eq(lines.next(), Some("one"))
    assert_eq(lines.next(), Some("two"))
    assert_eq(lines.next(), None)

    let split = @async_io.AsyncBufReader::new(
      @async_io.AsyncMemoryReader::new(b"a,b"[:]),
      capacity=2,
    ).split(b',')
    assert_eq(split.next(), Some(b"a"))
    assert_eq(split.next(), Some(b"b"))
    assert_eq(split.next(), None)

    let chain = @async_io.AsyncChain::new(
      @async_io.AsyncMemoryReader::new(b"ab"[:]),
      @async_io.AsyncMemoryReader::new(b"cd"[:]),
    )
    let take = @async_io.AsyncTake::new(chain, 3L)
    assert_eq(@async_io.AsyncRead::read_to_end(take), b"abc")
    assert_eq(take.remaining(), 0L)

    let direct = @async_io.AsyncBufReader::new(
      @async_io.AsyncMemoryReader::new(b"in"[:]),
      capacity=2,
    )
    assert_eq(@async_io.AsyncBufRead::fill_buf(direct).to_owned(), [b'i', b'n'])
    assert_eq(direct.buffered_len(), 2)
    let direct_input = FixedArray::make(2, (0).to_byte())
    assert_eq(
      @async_io.AsyncRead::read(direct, direct_input, offset=0, max_len=2),
      2,
    )
    assert_eq(
      @async_io.AsyncRead::read(
        direct,
        FixedArray::make(0, b'-'),
        offset=0,
        max_len=0,
      ),
      0,
    )

    let stream = @async_io.AsyncBufStream::new(
      @async_io.AsyncMemoryReader::new(b"in"[:]),
      @async_io.AsyncMemoryWriter::new(),
      capacity=2,
    )
    assert_true(@async_io.AsyncBufRead::has_data_left(stream))
    assert_eq(@async_io.AsyncBufRead::fill_buf(stream).to_owned(), [b'i', b'n'])
    let (observed_reader, _) = stream.into_parts()
    assert_eq(observed_reader.buffered_len(), 2)
    @async_io.AsyncBufRead::consume(stream, 0)
    let (after_consume, _) = stream.into_parts()
    assert_eq(after_consume.buffered_len(), 2)
    let input = FixedArray::make(2, (0).to_byte())
    assert_eq(@async_io.AsyncRead::read(stream, input), 2)
    assert_eq(input.unsafe_reinterpret_as_bytes(), b"in")
    @async_io.AsyncWrite::write_all(stream, b"out")
    @async_io.AsyncWrite::flush(stream)
    @async_io.AsyncWrite::shutdown(stream)
    let (_, writer) = stream.into_parts()
    assert_eq(writer.get_ref().to_bytes(), b"out")

    let delimited = @async_io.AsyncBufStream::new(
      @async_io.AsyncMemoryReader::new(b"x,y"[:]),
      @async_io.AsyncMemoryWriter::new(),
      capacity=2,
    )
    assert_eq(@async_io.AsyncBufRead::read_until(delimited, b','), b"x,")
  } catch {
    @syncio.IoError::Io(failure) =>
      fail("\{failure.operation}: \{failure.message}")
    error => raise error
  }
}

///|
struct OverReportingAsyncReader {}

///|
impl AsyncRead for OverReportingAsyncReader with fn read(
  _self,
  _destination,
  offset~ = 0,
  max_len~ = 0,
) {
  ignore(offset)
  max_len + 1
}

///|
async test "async cursor invalid and contract branches do not hide errors" {
  assert_eq(
    try {
      ignore(
        @async_io.AsyncTake::new(@async_io.AsyncMemoryReader::new(b""[:]), -1L),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  let invalid_take = @async_io.AsyncTake::new(
    @async_io.AsyncMemoryReader::new(b"x"[:]),
    1L,
  )
  let destination = FixedArray::make(1, (0).to_byte())
  assert_eq(
    try {
      ignore(
        @async_io.AsyncRead::read(
          invalid_take,
          destination,
          offset=2,
          max_len=1,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  let over = @async_io.AsyncTake::new(OverReportingAsyncReader::{ }, 1L)
  assert_eq(
    try {
      ignore(@async_io.AsyncRead::read(over, destination))
      false
    } catch {
      error => async_error_has_kind(error, @syncio.ContractViolation)
    },
    true,
  )
  let invalid_line = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b"\xFF\n"[:]),
    capacity=2,
  ).lines()
  assert_eq(
    try {
      ignore(invalid_line.next())
      false
    } catch {
      error => async_error_has_kind(error, @syncio.InvalidData)
    },
    true,
  )
  ignore(invalid_line.into_inner())
  let split = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b"x"[:]),
    capacity=1,
  ).split(b',')
  ignore(split.into_inner())
  assert_eq(
    try {
      ignore(
        @async_io.copy_bidirectional_with_sizes(
          TestDuplex::{ incoming: b"", position: 0, outgoing: [], },
          TestDuplex::{ incoming: b"", position: 0, outgoing: [], },
          0,
          1,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
}

///|
async test "bounded memory duplex waits transfers and drains before EOF" {
  let (left, right) = @async_io.duplex(capacity=2)
  assert_eq(left.capacity(), 2)
  let zero = FixedArray::make(0, (0).to_byte())
  assert_eq(@async_io.AsyncRead::read(right, zero), 0)
  assert_eq(@async_io.AsyncWrite::write(left, b"", offset=0, len=0), 0)
  @async_io.AsyncWrite::flush(left)
  @async.with_task_group(group => {
    let sender = group.spawn(() => {
      @async_io.AsyncWrite::write_all(left, b"ping")
      @async_io.AsyncWrite::shutdown(left)
    })
    assert_eq(@async_io.AsyncRead::read_to_end(right), b"ping")
    sender.wait()
  })
  @async_io.AsyncClose::close(left)
  @async_io.AsyncClose::close(right)
  assert_true(@async_io.AsyncClose::is_closed(left))
  assert_true(@async_io.AsyncClose::is_closed(right))
}

///|
async test "duplex cancellation preserves pending-data and progress contracts" {
  assert_eq(
    try {
      ignore(@async_io.duplex(capacity=0))
      false
    } catch {
      _ => true
    },
    true,
  )
  let (left, right) = @async_io.duplex(capacity=1)
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(left, b"x", offset=2, len=1))
      false
    } catch {
      error => async_error_has_kind(error, @syncio.InvalidInput)
    },
    true,
  )
  @async.with_task_group(group => {
    let waiting_read = group.spawn(() => {
      let byte = FixedArray::make(1, (0).to_byte())
      ignore(@async_io.AsyncRead::read(right, byte))
    })
    @async.pause()
    waiting_read.cancel()
    assert_eq(
      try {
        waiting_read.wait()
        false
      } catch {
        @async.WaitedTaskAlreadyCancelled => true
        error => raise error
      },
      true,
    )
    assert_eq(@async_io.AsyncWrite::write(left, b"a", offset=0, len=1), 1)
    let blocked_write = group.spawn(() => {
      ignore(@async_io.AsyncWrite::write(left, b"b", offset=0, len=1))
    })
    @async.pause()
    blocked_write.cancel()
    assert_eq(
      try {
        blocked_write.wait()
        false
      } catch {
        @async.WaitedTaskAlreadyCancelled => true
        error => raise error
      },
      true,
    )
    let received = FixedArray::make(1, (0).to_byte())
    @async_io.AsyncRead::read_exact(right, received)
    assert_eq(received.unsafe_reinterpret_as_bytes(), b"a")
  })
  @async_io.AsyncClose::close(right)
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(left, b"x", offset=0, len=1))
      false
    } catch {
      error => async_error_has_kind(error, @syncio.BrokenPipe)
    },
    true,
  )
  @async_io.AsyncWrite::shutdown(left)
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(left, b"x", offset=0, len=1))
      false
    } catch {
      error => async_error_has_kind(error, @syncio.Closed)
    },
    true,
  )
  let invalid = FixedArray::make(1, (0).to_byte())
  assert_eq(
    try {
      ignore(@async_io.AsyncRead::read(left, invalid, offset=2, max_len=1))
      false
    } catch {
      error => async_error_has_kind(error, @syncio.InvalidInput)
    },
    true,
  )
  @async_io.AsyncClose::close(left)
  assert_eq(@async_io.AsyncRead::read(left, invalid), 0)
}

///|
fn async_error_has_kind(error : Error, expected : @syncio.IoErrorKind) -> Bool {
  match error {
    @syncio.IoError::Io(failure) => failure.kind == expected
    _ => false
  }
}

///|
async test "AsyncBufReader merges small reads and recovers unread bytes" {
  let inner = @async_io.AsyncMemoryReader::new(b"one\ntwo"[:])
  let reader = @async_io.AsyncBufReader::new(inner, capacity=4)
  assert_eq(@async_io.AsyncBufRead::read_until(reader, b'\n'), b"one\n")
  let output = FixedArray::make(2, (0).to_byte())
  @async_io.AsyncRead::read_exact(reader, output)
  assert_eq(output.unsafe_reinterpret_as_bytes(), b"tw")
  let (_, unread) = reader.into_parts()
  assert_eq(unread, b"o")
}

///|
async test "async buffered seek accounts for unread and pending bytes" {
  let reader = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b"abcdef"[:]),
    capacity=4,
  )
  assert_eq(@async_io.AsyncBufRead::fill_buf(reader).to_owned(), [
    b'a', b'b', b'c', b'd',
  ])
  @async_io.AsyncBufRead::consume(reader, 1)
  assert_eq(@async_io.AsyncSeek::stream_position(reader), 1L)
  assert_eq(@async_io.AsyncSeek::seek(reader, Current(1L)), 2L)
  assert_eq(@async_io.AsyncSeek::seek(reader, Start(2L)), 2L)
  let byte = FixedArray::make(1, (0).to_byte())
  @async_io.AsyncRead::read_exact(reader, byte)
  assert_eq(byte.unsafe_reinterpret_as_bytes(), b"c")
  ignore(@async_io.AsyncBufReader::get_mut(reader))
  ignore(@async_io.AsyncBufReader::into_inner(reader))

  ensure_async_test_dir()
  let path = async_test_dir + "/buffered-seek.bin"
  let writer = @async_io.AsyncBufWriter::new(
    @async_io.AsyncFile::create(path),
    capacity=2,
  )
  ignore(@async_io.AsyncWrite::write(writer, b"a", offset=0, len=1))
  ignore(@async_io.AsyncWrite::write(writer, b"b", offset=0, len=1))
  ignore(@async_io.AsyncBufWriter::get_mut(writer))
  assert_eq(@async_io.AsyncSeek::seek(writer, Start(1L)), 1L)
  @async_io.AsyncWrite::write_all(writer, b"Z")
  assert_eq(@async_io.AsyncSeek::stream_position(writer), 2L)
  @async_io.AsyncClose::close(@async_io.AsyncBufWriter::get_ref(writer))
}

///|
struct PartialThenFailWriter {
  output : Array[Byte]
  mut calls : Int32
}

///|
impl AsyncWrite for PartialThenFailWriter with fn write(
  self,
  source,
  offset~,
  len~,
) {
  self.calls += 1
  if self.calls > 1 {
    raise @syncio.io_error(@syncio.BrokenPipe, "partial async writer")
  }
  let count = Int32::min(2, len)
  for i in 0..<count {
    self.output.push(source[offset + i])
  }
  count
}

///|
impl AsyncWrite for PartialThenFailWriter with fn flush(_self) {
  ()
}

///|
async test "AsyncBufWriter retains the uncommitted tail after flush failure" {
  let inner : PartialThenFailWriter = { output: [], calls: 0, }
  let writer = @async_io.AsyncBufWriter::new(inner, capacity=8)
  @async_io.AsyncWrite::write_all(writer, b"abcdef")
  let failed = try {
    @async_io.AsyncWrite::flush(writer)
    false
  } catch {
    _ => true
  }
  assert_eq(failed, true)
  let (recovered, pending) = writer.into_parts()
  assert_eq(Bytes::from_array(recovered.output), b"ab")
  assert_eq(pending.to_bytes(), b"cdef")
}

///|
async test "AsyncFile uses an explicit seekable offset" {
  ensure_async_test_dir()
  let path = async_test_dir + "/seekable.bin"
  let file = @async_io.AsyncFile::create(path)
  @async_io.AsyncWrite::write_all(file, b"abcdef")
  assert_eq(@async_io.AsyncSeek::seek(file, Start(2L)), 2L)
  assert_eq(@async_io.AsyncSeek::seek(file, Current(1L)), 3L)
  assert_eq(@async_io.AsyncSeek::seek(file, End(-1L)), 5L)
  assert_eq(
    try {
      ignore(@async_io.AsyncSeek::seek(file, Start(-1L)))
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(@async_io.AsyncSeek::seek(file, Start(2L)), 2L)
  @async_io.AsyncWrite::write_all(file, b"ZZ")
  assert_eq(@async_io.AsyncSeek::seek(file, Start(0L)), 0L)
  let output = FixedArray::make(6, (0).to_byte())
  @async_io.AsyncRead::read_exact(file, output)
  assert_eq(output.unsafe_reinterpret_as_bytes(), b"abZZef")
  @async_io.AsyncClose::close(file)
  assert_eq(@async_io.AsyncClose::is_closed(file), true)
}

///|
async test "socket.Tcp adapter performs an async loopback roundtrip" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_task_group(group => {
    let server_task = group.spawn(() => {
      let peer = server.accept()
      defer peer.close()
      let request = FixedArray::make(4, (0).to_byte())
      @async_io.AsyncRead::read_exact(peer, request)
      assert_eq(request.unsafe_reinterpret_as_bytes(), b"ping")
      @async_io.AsyncWrite::write_all(peer, b"pong")
    })
    let client = @socket.Tcp::connect(server.local_addr())
    defer client.close()
    @async_io.AsyncWrite::write_all(client, b"ping")
    @async_io.AsyncWrite::flush(client)
    let response = FixedArray::make(4, (0).to_byte())
    @async_io.AsyncRead::read_exact(client, response)
    assert_eq(response.unsafe_reinterpret_as_bytes(), b"pong")
    server_task.wait()
  })
}

///|
struct TestDuplex {
  incoming : Bytes
  mut position : Int32
  outgoing : Array[Byte]
}

///|
impl AsyncRead for TestDuplex with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  let count = Int32::min(max_len, self.incoming.length() - self.position)
  for i in 0..<count {
    destination[offset + i] = self.incoming[self.position + i]
  }
  self.position += count
  count
}

///|
impl AsyncWrite for TestDuplex with fn write(self, source, offset~, len~) {
  for i in 0..<len {
    self.outgoing.push(source[offset + i])
  }
  len
}

///|
impl AsyncWrite for TestDuplex with fn flush(_self) {
  ()
}

///|
struct ShutdownProbe {
  events : Array[String]
}

///|
impl AsyncWrite for ShutdownProbe with fn write(self, _source, offset~, len~) {
  ignore(offset)
  self.events.push("write")
  len
}

///|
impl AsyncWrite for ShutdownProbe with fn flush(self) {
  self.events.push("flush")
}

///|
impl AsyncWrite for ShutdownProbe with fn shutdown(self) {
  self.events.push("shutdown")
}

///|
struct ShutdownFailWriter {
  output : Array[Byte]
}

///|
impl AsyncWrite for ShutdownFailWriter with fn write(
  self,
  source,
  offset~,
  len~,
) {
  for i in 0..<len {
    self.output.push(source[offset + i])
  }
  len
}

///|
impl AsyncWrite for ShutdownFailWriter with fn flush(_self) {
  ()
}

///|
impl AsyncWrite for ShutdownFailWriter with fn shutdown(_self) {
  raise @syncio.io_error(@syncio.Backend, "injected async shutdown")
}

///|
struct ShortAsyncWriter {
  output : Array[Byte]
  max_chunk : Int32
}

///|
impl AsyncWrite for ShortAsyncWriter with fn write(self, source, offset~, len~) {
  let count = Int32::min(self.max_chunk, len)
  for i in 0..<count {
    self.output.push(source[offset + i])
  }
  count
}

///|
impl AsyncWrite for ShortAsyncWriter with fn flush(_self) {
  ()
}

///|
async test "buffered shutdown flushes pending bytes before the inner shutdown" {
  let probe : ShutdownProbe = { events: [], }
  let writer = @async_io.AsyncBufWriter::new(probe, capacity=8)
  ignore(@async_io.AsyncWrite::write(writer, b"ok", offset=0, len=2))
  @async_io.AsyncWrite::shutdown(writer)
  assert_eq(writer.get_ref().events, ["write", "shutdown"])
}

///|
async test "buffered shutdown preserves committed bytes and propagates failure" {
  let inner : ShutdownFailWriter = { output: [], }
  let writer = @async_io.AsyncBufWriter::new(inner, capacity=8)
  ignore(@async_io.AsyncWrite::write(writer, b"ok", offset=0, len=2))
  assert_eq(
    try {
      @async_io.AsyncWrite::shutdown(writer)
      false
    } catch {
      error => async_error_has_kind(error, @syncio.Backend)
    },
    true,
  )
  assert_eq(Bytes::from_array(inner.output), b"ok")
}

///|
async test "copy and copy_bidirectional report committed bytes" {
  let source = @async_io.AsyncMemoryReader::new(b"copy"[:])
  let destination = @async_io.AsyncMemoryWriter::new()
  assert_eq(@async_io.copy(source, destination, buffer_size=2), 4)
  assert_eq(destination.to_bytes(), b"copy")

  let left : TestDuplex = { incoming: b"left", position: 0, outgoing: [], }
  let right : TestDuplex = { incoming: b"right", position: 0, outgoing: [], }
  assert_eq(@async_io.copy_bidirectional_with_sizes(left, right, 2, 3), (4, 5))
  assert_eq(Bytes::from_array(left.outgoing), b"right")
  assert_eq(Bytes::from_array(right.outgoing), b"left")

  let empty_left : TestDuplex = { incoming: b"", position: 0, outgoing: [], }
  let empty_right : TestDuplex = { incoming: b"", position: 0, outgoing: [], }
  assert_eq(@async_io.copy_bidirectional(empty_left, empty_right), (0, 0))
}

///|
async test "copy fused write loop preserves short progress and errors" {
  let short : ShortAsyncWriter = { output: [], max_chunk: 2, }
  assert_eq(
    @async_io.copy(
      @async_io.AsyncMemoryReader::new(b"abcdef"[:]),
      short,
      buffer_size=4,
    ),
    6,
  )
  assert_eq(Bytes::from_array(short.output), b"abcdef")

  assert_eq(
    try {
      ignore(
        @async_io.copy(
          @async_io.AsyncMemoryReader::new(b"x"[:]),
          AlwaysZeroAsyncWriter::Zero,
          buffer_size=1,
        ),
      )
      false
    } catch {
      error => async_error_has_kind(error, @syncio.WriteZero)
    },
    true,
  )
  assert_eq(
    try {
      ignore(
        @async_io.copy(
          @async_io.AsyncMemoryReader::new(b"x"[:]),
          InvalidAsyncWriter::InvalidAsyncWriter,
          buffer_size=1,
        ),
      )
      false
    } catch {
      error => async_error_has_kind(error, @syncio.ContractViolation)
    },
    true,
  )
}

///|
async test "AsyncTcp wrappers track close state" {
  let listener = @async_io.AsyncTcpListener::bind("127.0.0.1:0")
  @async.with_task_group(group => {
    let server_task = group.spawn(() => {
      let peer = listener.accept()
      let byte = FixedArray::make(1, (0).to_byte())
      @async_io.AsyncRead::read_exact(peer, byte)
      assert_eq(@async_io.AsyncRead::read(peer, byte), 0)
      @async_io.AsyncWrite::write_all(peer, b"y")
      @async_io.AsyncClose::close(peer)
      assert_eq(@async_io.AsyncClose::is_closed(peer), true)
    })
    let client = @async_io.AsyncTcpStream::connect(
      "127.0.0.1",
      listener.local_port(),
    )
    @async_io.AsyncWrite::write_all(client, b"x")
    @async_io.AsyncWrite::shutdown(client)
    assert_eq(@async_io.read_to_end(client), b"y")
    @async_io.AsyncClose::close(client)
    @async_io.AsyncClose::close(client)
    let closed = try {
      @async_io.AsyncWrite::shutdown(client)
      false
    } catch {
      err => async_error_has_kind(err, @syncio.Closed)
    }
    assert_true(closed)
    assert_eq(@async_io.AsyncClose::is_closed(client), true)
    let closed_dst = FixedArray::make(1, (0).to_byte())
    assert_eq(
      try {
        ignore(@async_io.AsyncRead::read(client, closed_dst))
        false
      } catch {
        _ => true
      },
      true,
    )
    assert_eq(
      try {
        ignore(@async_io.AsyncWrite::write(client, b"x", offset=0, len=1))
        false
      } catch {
        _ => true
      },
      true,
    )
    @async_io.AsyncWrite::flush(client)
    server_task.wait()
  })
  @async_io.AsyncClose::close(listener)
  assert_eq(@async_io.AsyncClose::is_closed(listener), true)
}

///|
enum AlwaysZeroAsyncWriter {
  Zero
}

///|
impl AsyncWrite for AlwaysZeroAsyncWriter with fn write(
  _self,
  _source,
  offset~,
  len~,
) {
  ignore(offset)
  ignore(len)
  0
}

///|
impl AsyncWrite for AlwaysZeroAsyncWriter with fn flush(_self) {
  ()
}

///|
async test "async defaults reject invalid ranges and zero progress" {
  let reader = @async_io.AsyncMemoryReader::new(b"x"[:])
  let dst = FixedArray::make(1, (0).to_byte())
  let invalid_read = try {
    @async_io.AsyncRead::read_exact(reader, dst, offset=2, len=1)
    false
  } catch {
    _ => true
  }
  assert_eq(invalid_read, true)
  let eof = @async_io.AsyncMemoryReader::new(b""[:])
  let eof_result = try {
    @async_io.AsyncRead::read_exact(eof, dst)
    false
  } catch {
    _ => true
  }
  assert_eq(eof_result, true)
  let writer = AlwaysZeroAsyncWriter::Zero
  let zero_result = try {
    @async_io.AsyncWrite::write_all(writer, b"x")
    false
  } catch {
    _ => true
  }
  assert_eq(zero_result, true)
  let invalid_write = try {
    @async_io.AsyncWrite::write_all(
      @async_io.AsyncMemoryWriter::new(),
      b"x",
      offset=2,
      len=1,
    )
    false
  } catch {
    _ => true
  }
  assert_eq(invalid_write, true)
}

///|
async test "async memory and buffering error branches are exercised" {
  let memory = @async_io.AsyncMemoryReader::new(b"abc"[:])
  let dst = FixedArray::make(3, (0).to_byte())
  assert_eq(@async_io.AsyncSeek::seek(memory, Start(1L)), 1L)
  assert_eq(@async_io.AsyncSeek::seek(memory, End(-1L)), 2L)
  assert_eq(@async_io.AsyncSeek::stream_position(memory), 2L)
  @async_io.AsyncSeek::rewind(memory)
  let bad_seek = try {
    ignore(@async_io.AsyncSeek::seek(memory, Current(-1L)))
    false
  } catch {
    _ => true
  }
  assert_eq(bad_seek, true)
  @async_io.AsyncClose::close(memory)
  assert_eq(@async_io.AsyncClose::is_closed(memory), true)
  let closed_read = try {
    ignore(@async_io.AsyncRead::read(memory, dst))
    false
  } catch {
    _ => true
  }
  assert_eq(closed_read, true)

  assert_eq(
    try {
      ignore(
        @async_io.AsyncBufReader::new(
          @async_io.AsyncMemoryReader::new(b"x"[:]),
          capacity=0,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  let empty_reader = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b""[:]),
    capacity=2,
  )
  assert_eq(@async_io.AsyncRead::read(empty_reader, dst), 0)
  assert_eq(@async_io.AsyncBufReader::get_ref(empty_reader).position, 0)
  let buffered = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b"1234"[:]),
    capacity=2,
  )
  assert_eq(@async_io.AsyncRead::read(buffered, dst, max_len=3), 3)

  assert_eq(
    try {
      ignore(
        @async_io.AsyncBufWriter::new(
          @async_io.AsyncMemoryWriter::new(),
          capacity=0,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  let direct = @async_io.AsyncBufWriter::new(
    @async_io.AsyncMemoryWriter::new(),
    capacity=2,
  )
  assert_eq(@async_io.AsyncWrite::write(direct, b"large", offset=0, len=5), 5)
  @async_io.AsyncWrite::flush(direct)
  let finished = @async_io.AsyncBufWriter::finish(
    @async_io.AsyncBufWriter::new(
      @async_io.AsyncMemoryWriter::new(),
      capacity=2,
    ),
  )
  ignore(finished)
}

///|
async test "async file adapters support read-only open and direct runtime adapters" {
  ensure_async_test_dir()
  let path = async_test_dir + "/adapter.bin"
  @async_io.write_file(path, b"adapter"[:])
  let file = @async_io.AsyncFile::open_read(path)
  let data = FixedArray::make(7, (0).to_byte())
  assert_eq(@async_io.AsyncRead::read(file, data, offset=7), 0)
  assert_eq(@async_io.AsyncWrite::write(file, b"", offset=0, len=0), 0)
  assert_eq(@async_io.AsyncSeek::stream_position(file), 0L)
  @async_io.AsyncRead::read_exact(file, data)
  assert_eq(data.unsafe_reinterpret_as_bytes(), b"adapter")
  let denied = try {
    @async_io.AsyncWrite::write_all(file, b"x")
    false
  } catch {
    @syncio.IoError::Io(_) => true
    err => raise err
  }
  assert_true(denied)
  assert_eq(@async_io.AsyncSeek::stream_position(file), 7L)
  @async_io.AsyncClose::close(file)
  let closed_flush = try {
    @async_io.AsyncWrite::flush(file)
    false
  } catch {
    err => async_error_has_kind(err, @syncio.Closed)
  }
  assert_true(closed_flush)
  let closed_seek = try {
    ignore(@async_io.AsyncSeek::stream_position(file))
    false
  } catch {
    _ => true
  }
  assert_eq(closed_seek, true)

  let runtime_file = @fs.open(path, mode=@fs.ReadOnly)
  let runtime_data = FixedArray::make(7, (0).to_byte())
  assert_eq(@async_io.AsyncRead::read(runtime_file, runtime_data, max_len=0), 0)
  assert_eq(@async_io.AsyncRead::read(runtime_file, runtime_data), 7)
  let write_failed = try {
    @async_io.AsyncWrite::write_all(runtime_file, b"x")
    false
  } catch {
    @syncio.IoError::Io(_) => true
    err => raise err
  }
  assert_true(write_failed)
  runtime_file.close()
  let runtime_writer = @fs.open(
    path,
    mode=@fs.WriteOnly,
    create_mode=@fs.CreateOrTruncate,
  )
  assert_eq(
    @async_io.AsyncWrite::write(runtime_writer, b"ok", offset=0, len=2),
    2,
  )
  let read_failed = try {
    ignore(@async_io.AsyncRead::read(runtime_writer, runtime_data))
    false
  } catch {
    @syncio.IoError::Io(_) => true
    err => raise err
  }
  assert_true(read_failed)
  @async_io.AsyncWrite::flush(runtime_writer)
  runtime_writer.close()
}

///|
enum InvalidAsyncReader {
  InvalidAsyncReader
}

///|
impl AsyncRead for InvalidAsyncReader with fn read(
  _self,
  _destination,
  offset~ = 0,
  max_len~ = 0,
) {
  ignore(offset)
  if max_len == 0 {
    -1
  } else {
    max_len + 1
  }
}

///|
enum InvalidAsyncWriter {
  InvalidAsyncWriter
}

///|
impl AsyncWrite for InvalidAsyncWriter with fn write(
  _self,
  _source,
  offset~,
  len~,
) {
  ignore(offset)
  if len == 0 {
    -1
  } else {
    len + 1
  }
}

///|
impl AsyncWrite for InvalidAsyncWriter with fn flush(_self) {
  ()
}

///|
async test "async contract and closed-state branches are explicit" {
  let dst = FixedArray::make(2, (0).to_byte())
  assert_eq(
    try {
      ignore(
        @async_io.AsyncRead::read_exact(
          InvalidAsyncReader::InvalidAsyncReader,
          dst,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(
    try {
      ignore(
        @async_io.AsyncRead::read_to_end(InvalidAsyncReader::InvalidAsyncReader),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(
    try {
      ignore(
        @async_io.AsyncWrite::write_all(
          InvalidAsyncWriter::InvalidAsyncWriter,
          b"x",
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )

  let memory = @async_io.AsyncMemoryReader::new(b"x"[:])
  assert_eq(
    try {
      ignore(@async_io.AsyncRead::read(memory, dst, offset=2, max_len=1))
      false
    } catch {
      _ => true
    },
    true,
  )
  let writer = @async_io.AsyncMemoryWriter::new()
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(writer, b"x", offset=2, len=1))
      false
    } catch {
      _ => true
    },
    true,
  )
  @async_io.AsyncClose::close(writer)
  assert_eq(@async_io.AsyncClose::is_closed(writer), true)
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(writer, b"x", offset=0, len=1))
      false
    } catch {
      _ => true
    },
    true,
  )
  @async_io.AsyncClose::close(writer)
}

///|
async test "async buffered wrappers cover EOF, invalid ranges, and write failures" {
  let reader = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b"abc"[:]),
    capacity=2,
  )
  let invalid = try {
    ignore(
      @async_io.AsyncRead::read(
        reader,
        FixedArray::make(1, (0).to_byte()),
        offset=2,
        max_len=1,
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_eq(invalid, true)
  let line = @async_io.AsyncBufRead::read_until(reader, b'\n')
  assert_eq(line, b"abc")
  assert_eq(@async_io.AsyncBufRead::fill_buf(reader).to_owned(), [])
  assert_eq(@async_io.AsyncBufReader::get_ref(reader).position, 3)
  assert_eq(
    try {
      @async_io.AsyncBufRead::consume(reader, 1)
      false
    } catch {
      _ => true
    },
    true,
  )
  let zero = @async_io.AsyncBufWriter::new(
    AlwaysZeroAsyncWriter::Zero,
    capacity=2,
  )
  ignore(@async_io.AsyncWrite::write(zero, b"x", offset=0, len=1))
  assert_eq(
    try {
      @async_io.AsyncWrite::flush(zero)
      false
    } catch {
      _ => true
    },
    true,
  )
  let invalid_writer = @async_io.AsyncBufWriter::new(
    @async_io.AsyncMemoryWriter::new(),
    capacity=2,
  )
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(invalid_writer, b"x", offset=2, len=1))
      false
    } catch {
      _ => true
    },
    true,
  )
  ignore(@async_io.AsyncBufWriter::get_ref(invalid_writer))

  let contract_writer = @async_io.AsyncBufWriter::new(
    InvalidAsyncWriter::InvalidAsyncWriter,
    capacity=2,
  )
  ignore(@async_io.AsyncWrite::write(contract_writer, b"x", offset=0, len=1))
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::flush(contract_writer))
      false
    } catch {
      _ => true
    },
    true,
  )
}

///|
async test "async native wrappers reject operations after close" {
  ensure_async_test_dir()
  let path = async_test_dir + "/closed.bin"
  let file = @async_io.AsyncFile::create(path)
  @async_io.AsyncClose::close(file)
  let dst = FixedArray::make(1, (0).to_byte())
  assert_eq(
    try {
      ignore(@async_io.AsyncRead::read(file, dst))
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(
    try {
      ignore(@async_io.AsyncWrite::write(file, b"x", offset=0, len=1))
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(
    try {
      ignore(@async_io.AsyncSeek::seek(file, Current(0L)))
      false
    } catch {
      _ => true
    },
    true,
  )
  assert_eq(
    try {
      ignore(@async_io.AsyncSeek::seek(file, Start(-1L)))
      false
    } catch {
      _ => true
    },
    true,
  )

  let listener = @async_io.AsyncTcpListener::bind("127.0.0.1:0")
  @async_io.AsyncClose::close(listener)
  assert_eq(
    try {
      ignore(listener.accept())
      false
    } catch {
      _ => true
    },
    true,
  )
}

///|
async test "async buffered paths flush full buffers and copy files" {
  let empty = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(b""[:]),
    capacity=2,
  )
  let one = FixedArray::make(1, (0).to_byte())
  assert_eq(@async_io.AsyncRead::read(empty, one), 0)

  let writer = @async_io.AsyncBufWriter::new(
    @async_io.AsyncMemoryWriter::new(),
    capacity=2,
  )
  ignore(@async_io.AsyncWrite::write(writer, b"a", offset=0, len=1))
  ignore(@async_io.AsyncWrite::write(writer, b"b", offset=0, len=1))
  ignore(@async_io.AsyncWrite::write(writer, b"c", offset=0, len=1))
  @async_io.AsyncWrite::flush(writer)
  assert_eq(@async_io.AsyncBufWriter::get_ref(writer).to_bytes(), b"abc")

  ensure_async_test_dir()
  let source_path = async_test_dir + "/copy-source.bin"
  let destination_path = async_test_dir + "/copy-destination.bin"
  @async_io.write_file(source_path, b"copy-file"[:])
  let progress = @async_io.copy_file(
    source_path,
    destination_path,
    buffer_size=3,
  )
  assert_eq(progress.bytes_copied, 9)
  assert_eq(
    try {
      ignore(
        @async_io.copy(
          @async_io.AsyncMemoryReader::new(b"x"[:]),
          @async_io.AsyncMemoryWriter::new(),
          buffer_size=0,
        ),
      )
      false
    } catch {
      _ => true
    },
    true,
  )
}

///|
async test "async cursors bulk-copy large lines and delimiter-free segments" {
  let line_payload = Bytes::makei(65537, index => {
    if index == 65536 {
      b'\n'
    } else {
      b'a'
    }
  })
  let lines = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(line_payload[:]),
    capacity=257,
  ).lines()
  let line = lines.next().unwrap()
  assert_eq(line.length(), 65536)
  assert_eq(line[0], 'a')
  assert_eq(line[65535], 'a')
  assert_eq(lines.next(), None)

  let segment_payload = Bytes::makei(65536, _ => b'z')
  let segments = @async_io.AsyncBufReader::new(
    @async_io.AsyncMemoryReader::new(segment_payload[:]),
    capacity=257,
  ).split(b',')
  let segment = segments.next().unwrap()
  assert_eq(segment.length(), 65536)
  assert_eq(segment[0], b'z')
  assert_eq(segment[65535], b'z')
  assert_eq(segments.next(), None)
}

///|
async test "empty async chain read preserves the first stream" {
  let chain = @async_io.AsyncChain::new(
    @async_io.AsyncMemoryReader::new(b"a"),
    @async_io.AsyncMemoryReader::new(b"b"),
  )
  assert_eq(@async_io.AsyncRead::read(chain, FixedArray::make(0, b'-')), 0)
  let invalid = try {
    ignore(
      @async_io.AsyncRead::read(chain, FixedArray::make(1, b'-'), offset=2),
    )
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_true(invalid)
  assert_eq(@async_io.read_to_end(chain), b"ab")
}

///|
async test "async copy rejects invalid progress before writing" {
  let sink = @async_io.AsyncMemoryWriter::new()
  let invalid = try {
    ignore(
      @async_io.copy(
        InvalidAsyncReader::InvalidAsyncReader,
        sink,
        buffer_size=2,
      ),
    )
    false
  } catch {
    err => async_error_has_kind(err, @syncio.ContractViolation)
  }
  assert_true(invalid)
  assert_eq(sink.to_bytes(), b"")
}

///|
async test "async copy counts committed bytes across chunks on error" {
  let sink : PartialThenFailWriter = { output: [], calls: 0, }
  let progress = @async_io.copy(
    @async_io.AsyncMemoryReader::new(b"abcd"),
    sink,
    buffer_size=2,
  ) catch {
    @syncio.IoError::Io(failure) => failure.progress
    err => raise err
  }
  assert_eq(progress, 2)
  assert_eq(Bytes::from_array(sink.output), b"ab")
}

///|
async test "async buffered recovery snapshots survive writer reuse" {
  let writer = @async_io.AsyncBufWriter::new(
    @async_io.AsyncMemoryWriter::new(),
    capacity=4,
  )
  @async_io.write_all(writer, b"ab")
  let (_, pending) = writer.into_parts()
  @async_io.AsyncWrite::flush(writer)
  @async_io.write_all(writer, b"cd")
  assert_eq(pending.to_bytes(), b"ab")
}

///|
async test "duplex owns queued bytes while copy reuses its scratch array" {
  let (outgoing, incoming) = @async_io.duplex(capacity=2)
  @async.with_task_group(group => {
    let sender = group.spawn(() => {
      let reader = @async_io.AsyncMemoryReader::new(b"abcdef")
      assert_eq(@async_io.copy(reader, outgoing, buffer_size=2), 6)
      @async_io.AsyncWrite::shutdown(outgoing)
    })
    @async.pause()
    let data = @async_io.read_to_end(incoming)
    sender.wait()
    assert_eq(data, b"abcdef")
  })
}

///|
async test "async copy flushes a buffered destination at EOF" {
  let sink = @async_io.AsyncMemoryWriter::new()
  let buffered = @async_io.AsyncBufWriter::new(sink, capacity=16)
  assert_eq(
    @async_io.copy(@async_io.AsyncMemoryReader::new(b"abc"), buffered),
    3,
  )
  assert_eq(sink.to_bytes(), b"abc")
}

///|
async test "file ranges cannot be silently clamped or advance the offset on failure" {
  ensure_async_test_dir()
  let file = @async_io.AsyncFile::create(async_test_dir + "/ranges.bin")
  defer @async.protect_from_cancel(() => @async_io.AsyncClose::close(file))
  let invalid = try {
    ignore(@async_io.AsyncWrite::write(file, b"ab", offset=1, len=2))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_true(invalid)
  assert_eq(@async_io.AsyncSeek::stream_position(file), 0L)
}

///|
async test "buffered async reads reject over-reporting before exposing bytes" {
  let reader = @async_io.AsyncBufReader::new(
    InvalidAsyncReader::InvalidAsyncReader,
    capacity=2,
  )
  let invalid = try {
    ignore(@async_io.AsyncBufRead::fill_buf(reader))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.ContractViolation)
  }
  assert_true(invalid)
  assert_eq(reader.buffered_len(), 0)
}

///|
async test "buffered bypass validates the underlying writer and skips empty writes" {
  let writer = @async_io.AsyncBufWriter::new(
    InvalidAsyncWriter::InvalidAsyncWriter,
    capacity=2,
  )
  assert_eq(@async_io.AsyncWrite::write(writer, b"", offset=0, len=0), 0)
  let invalid = try {
    ignore(@async_io.AsyncWrite::write(writer, b"ab", offset=0, len=2))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.ContractViolation)
  }
  assert_true(invalid)
  assert_eq(writer.buffered_len(), 0)
}
