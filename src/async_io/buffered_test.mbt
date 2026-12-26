///|
async test "cancelled flush commits short writes once and keeps exactly the suffix" {
  let output = SlowWriter::new()
  let writer = @async_io.AsyncBufWriter::new(output, capacity=6)
  @async_io.write_all(writer, b"abcde")
  @async.with_task_group(g => {
    let flush = g.spawn(() => @async_io.AsyncWrite::flush(writer))
    @async.pause()
    assert_eq(output.out, [b'a'])
    flush.cancel()
    try flush.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      e => raise e
    } noraise {
      _ => fail("expected cancellation")
    }
  })
  assert_eq(writer.buffered_len(), 4)
  assert_true(physical_equal(writer.get_ref(), output))
  assert_true(physical_equal(writer.finish(), output))
  assert_eq(Bytes::from_array(output.out), b"abcde")
  assert_eq(output.flushes, 1)
}

///|
async test "buffered drain failure reports no progress for a fresh write" {
  let out = SlowWriter::new(stop=2)
  let writer = @async_io.AsyncBufWriter::new(out, capacity=4)
  assert_eq(@async_io.AsyncWrite::write(writer, b"123", offset=0, len=3), 3)
  assert_eq(
    @async_io.AsyncWrite::write_shared(
      writer,
      @buffer.SharedBytes::from_bytes(b"45"),
    ),
    1,
  )
  let err = failure(() => @async_io.write_all(writer, b"new"))
  assert_eq((err.kind, err.progress), (StorageFull, 0L))
  let (underlying, pending) = writer.into_parts()
  assert_eq(Bytes::from_array(underlying.out), b"12")
  assert_eq(pending.to_bytes(), b"34")
  assert_eq(writer.buffered_len(), 0)
  let writer = @async_io.AsyncBufWriter::new(
    SlowWriter::new(stop=2),
    capacity=3,
  )
  @async_io.write_all(writer, b"xy")
  let err = failure(() => @async_io.AsyncWrite::flush(writer))
  assert_eq((err.operation, err.progress), ("flush", 2L))
  assert_eq(writer.buffered_len(), 0)
}

///|
async test "line and split iterators retain partial records across cancellation" {
  let (out, input) = @async_io.duplex(capacity=16)
  let reader = @async_io.AsyncBufReader::new(input, capacity=2)
  let lines = reader.lines()
  @async_io.write_all(out, b"one\r")
  @async.with_task_group(g => {
    let task = g.spawn(() => lines.next())
    @async.pause()
    assert_true(task.try_wait() is None)
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      e => raise e
    } noraise {
      _ => fail("partial line escaped")
    }
  })
  @async_io.write_all(out, b"\n\n:)||last")
  @async_io.AsyncWrite::shutdown(out)
  assert_eq(lines.next(), Some("one"))
  assert_eq(lines.next(), Some(""))
  let split = lines.into_inner().split(b'|')
  assert_eq(split.next(), Some(b":)"))
  assert_eq(split.next(), Some(b""))
  assert_eq(split.next(), Some(b"last"))
  assert_eq(split.next(), None)
  assert_false(@async_io.AsyncBufRead::has_data_left(split.into_inner()))
  assert_eq(lines.next(), None)
}

///|
async test "buffered reads and seeks agree on the logical position even after failed seek" {
  let src = @async_io.AsyncMemoryReader::new(b"abcdef")
  let r = @async_io.AsyncBufReader::new(src, capacity=4)
  assert_true(physical_equal(r.get_mut(), src))
  assert_eq(@async_io.AsyncRead::read_u8(r), b'a')
  assert_eq(@async_io.AsyncSeek::stream_position(r), 1L)
  assert_eq(r.buffered_len(), 3)
  assert_eq(
    failure(() => @async_io.AsyncSeek::seek(r, Current(-2))).kind,
    InvalidInput,
  )
  assert_eq(r.buffered_len(), 3)
  assert_eq(@async_io.AsyncSeek::seek(r, Current(1)), 2L)
  let dst = FixedArray::make(4, b'.')
  assert_eq(@async_io.AsyncRead::read(r, dst, max_len=1), 1)
  let (inner, read_ahead) = r.into_shared_parts()
  assert_eq(read_ahead.to_bytes(), b"def")
  @async_io.AsyncSeek::rewind(inner)
  assert_eq(
    @async_io.AsyncRead::poll_read(r, dst, offset=0, max_len=4),
    Some(4),
  )
  assert_eq(@async_io.AsyncRead::read(r, dst, max_len=1), 1)
  assert_eq(r.into_parts().1, b"f")
  assert_eq(read_ahead.to_bytes(), b"def")
  assert_eq(
    failure(() => @async_io.AsyncBufRead::consume(r, 1)).kind,
    InvalidInput,
  )
  @async_io.AsyncSeek::rewind(r)
  assert_eq(@async_io.AsyncRead::read(r, dst), 4)
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b"abcd")
}

///|
async test "buffered duplex handles input and output independently" {
  let r = @async_io.AsyncMemoryReader::new(b"a:x")
  let w = @async_io.AsyncMemoryWriter::new()
  let stream = @async_io.AsyncBufStream::new(r, w, capacity=4)
  let (reader, writer) = stream.into_parts()
  assert_eq(@async_io.AsyncWrite::write(stream, b"-y", offset=1, len=1), 1)
  assert_eq(@async_io.AsyncBufRead::read_until(stream, b':'), b"a:")
  assert_eq(reader.buffered_len(), 1)
  assert_eq(writer.buffered_len(), 1)
  assert_eq(w.to_bytes(), b"")
  assert_eq(
    @async_io.AsyncWrite::write_shared(
      stream,
      @buffer.SharedBytes::from_bytes(b"x"),
    ),
    1,
  )
  assert_eq(@async_io.AsyncRead::read_u8(stream), b'x')
  @async_io.write_all(stream, b"z")
  @async_io.AsyncWrite::flush(stream)
  assert_eq(w.to_bytes(), b"yxz")
  let frozen = w.to_shared_bytes()
  @async_io.write_all_shared(stream, @buffer.SharedBytes::from_bytes(b"12345"))
  @async_io.AsyncWrite::shutdown(stream)
  assert_eq(frozen.to_bytes(), b"yxz")
  assert_eq(w.to_bytes(), b"yxz12345")
  assert_true(@async_io.AsyncClose::is_closed(w))
  assert_eq(failure(() => @async_io.write_all(w, b"!")).kind, Closed)
  @async_io.AsyncClose::close(w)
}

///|
async test "copy_bidirectional permits a response after a request half-close" {
  @async.with_timeout(5000, () => {
    let (client, left) = @async_io.duplex(capacity=2)
    let (right, server) = @async_io.duplex(capacity=1)
    @async.with_task_group(g => {
      let pump = g.spawn(() => {
        @async_io.copy_bidirectional_with_sizes(left, right, 2, 3)
      })
      let peer = g.spawn(() => {
        assert_eq(@async_io.read_to_end(server), b"request")
        @async_io.write_all(server, b"reply")
        @async_io.AsyncWrite::shutdown(server)
      })
      @async_io.write_all(client, b"request")
      @async_io.AsyncWrite::shutdown(client)
      assert_eq(@async_io.read_to_end(client), b"reply")
      peer.wait()
      assert_eq(pump.wait(), (7L, 5L))
    })
    assert_eq(@async_io.copy_bidirectional(left, right), (0L, 0L))
    assert_eq(
      failure(() => @async_io.copy_bidirectional_with_sizes(left, right, 1, 0)).kind,
      InvalidInput,
    )
  })
}

///|
impl @async_io.AsyncBufRead for PacketReader with fn fill_buf(self) {
  if self.interrupt {
    self.interrupt = false
    raise @io.io_error(Interrupted, "fill")
  }
  guard self.packets.get(0) is Some(bytes) else { return [] }
  bytes.to_array()[:]
}

///|
impl @async_io.AsyncBufRead for PacketReader with fn consume(self, n) {
  self.calls += 1
  if self.calls == 2 {
    raise @io.io_error(Backend, "consume")
  }
  let packet = self.packets[0]
  if packet.length() == n {
    ignore(self.packets.remove(0))
  } else {
    self.packets[0] = packet[n:].to_owned()
  }
}

///|
async test "read_until retries a clean interruption and reports only committed input" {
  let r : PacketReader = {
    packets: [b"ab", b"|cd"],
    calls: 0,
    interrupt: true,
  }
  let err = failure(() => @async_io.AsyncBufRead::read_until(r, b'|'))
  assert_eq((err.kind, err.progress), (Backend, 2L))
  assert_eq(@async_io.AsyncBufRead::read_until(r, b'|'), b"|")
  assert_eq(@async_io.AsyncBufRead::read_until(r, b'|'), b"cd")
  assert_eq(@async_io.AsyncBufRead::read_until(r, b'|'), b"")
}

///|
async test "UTF-8 errors and an external rewind are isolated to the affected read" {
  let input = @async_io.AsyncMemoryReader::new(b"\xff\nvalid\n")
  let reader = @async_io.AsyncBufReader::new(input, capacity=3)
  let lines = reader.lines()
  let err = failure(() => lines.next())
  assert_eq((err.kind, err.progress), (InvalidData, 2L))
  assert_eq(lines.next(), Some("valid"))
  @async_io.AsyncSeek::rewind(reader)
  assert_eq(@async_io.AsyncRead::read(reader, []), 0)
  assert_eq(
    @async_io.AsyncRead::poll_read(reader, [], offset=0, max_len=0),
    Some(0),
  )
  assert_true(@async_io.AsyncBufRead::has_data_left(reader))
  @async_io.AsyncSeek::rewind(input)
  assert_eq(
    failure(() => @async_io.AsyncSeek::stream_position(reader)).kind,
    ContractViolation,
  )
  @async_io.AsyncSeek::rewind(reader)
  assert_eq(@async_io.AsyncSeek::stream_position(reader), 0L)
}
