///|
fn joined() -> @async_io.AsyncChain[
  @async_io.AsyncMemoryReader,
  @async_io.AsyncMemoryReader,
] {
  @async_io.AsyncChain::new(
    @async_io.AsyncMemoryReader::new(b"ab"),
    @async_io.AsyncMemoryReader::new(b"cde"),
  )
}

///|
async test "ready and suspending take and chain adapters switch at the same byte" {
  for poll in [true, false] {
    let r = joined()
    let take = @async_io.AsyncTake::new(r, 4)
    let dst = FixedArray::make(6, b'.')
    assert_eq(@async_io.AsyncRead::read(r, dst, max_len=0), 0)
    assert_eq(
      @async_io.AsyncRead::poll_read(r, dst, offset=2, max_len=0),
      Some(0),
    )
    for i in 0..<5 {
      let expected = if i == 4 { 0 } else { 1 }
      let pos = 1 + i
      if poll {
        assert_eq(
          @async_io.AsyncRead::poll_read(take, dst, offset=pos, max_len=1),
          Some(expected),
        )
      } else {
        assert_eq(
          @async_io.AsyncRead::read(take, dst, offset=pos, max_len=1),
          expected,
        )
      }
      assert_eq(take.remaining(), (3 - i).max(0).to_int64())
    }
    assert_eq(dst.unsafe_reinterpret_as_bytes(), b".abcd.")
    assert_eq(@async_io.read_to_end(r), b"e")
  }
}

///|
async test "an unsupported poll leaves limited input untouched until a read commits" {
  let src : PacketReader = {
    packets: [b"ab", b"c"],
    calls: 0,
    interrupt: false,
  }
  let r = @async_io.AsyncChain::new(src, @async_io.AsyncMemoryReader::new(b"d"))
  let take = @async_io.AsyncTake::new(r, 4)
  let buf = @async_io.AsyncBufReader::new(take, capacity=2)
  let dst = FixedArray::make(4, b'_')
  assert_eq(
    @async_io.AsyncRead::poll_read(buf, dst, offset=0, max_len=0),
    Some(0),
  )
  assert_eq(@async_io.AsyncRead::read(buf, dst, max_len=0), 0)
  for size in [1, 3] {
    assert_eq(
      @async_io.AsyncRead::poll_read(buf, dst, offset=0, max_len=size),
      None,
    )
  }
  assert_eq(src.calls, 0)
  assert_eq(take.remaining(), 4L)
  @async_io.AsyncRead::read_exact(buf, dst)
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b"abcd")
  assert_eq(take.remaining(), 0L)
}

///|
async test "shared adapter limits work with direct reads and with pending polls" {
  let r = joined()
  let take = @async_io.AsyncTake::new(r, 4)
  assert_eq(
    @async_io.AsyncRead::try_read_shared(r, max_len=0),
    Some(@buffer.SharedBytes::new()),
  )
  assert_eq(
    @async_io.AsyncRead::poll_read_shared(r, max_len=0),
    Some(@buffer.SharedBytes::new()),
  )
  for expect in [b"ab", b"cd", b""] {
    let bytes = @async_io.AsyncRead::try_read_shared(take, max_len=9)
    assert_eq(bytes, Some(@buffer.SharedBytes::from_bytes(expect)))
  }
  assert_eq(take.remaining(), 0L)
  assert_eq(@async_io.read_to_end(r), b"e")
  let (a, b) = @async_io.duplex(capacity=1)
  let chain = @async_io.AsyncChain::new(
    @async_io.AsyncMemoryReader::new(b""),
    b,
  )
  let dst = FixedArray::make(1, b'_')
  assert_eq(
    @async_io.AsyncRead::poll_read(chain, dst, offset=0, max_len=1),
    None,
  )
  assert_eq(@async_io.AsyncRead::poll_read_shared(chain, max_len=1), None)
  @async_io.write_all(a, b"x")
  assert_eq(@async_io.AsyncRead::read_u8(chain), b'x')
  @async_io.AsyncWrite::shutdown(a)
  assert_eq(@async_io.read_to_end(chain), b"")
}

///|
async test "an invalid request changes neither byte credit nor the stream position" {
  let r = joined()
  let take = @async_io.AsyncTake::new(r, 2)
  let w = @async_io.AsyncMemoryWriter::new()
  assert_eq(failure(() => @async_io.AsyncTake::new(r, -1)).kind, InvalidInput)
  assert_eq(
    failure(() => @async_io.AsyncRead::poll_read_shared(r, max_len=-1)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @async_io.AsyncRead::try_read_shared(r, max_len=-1)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @async_io.AsyncRead::poll_read_shared(take, max_len=-1)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @async_io.AsyncBufReader::new(r, capacity=0)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @async_io.AsyncBufWriter::new(w, capacity=-1)).kind,
    InvalidInput,
  )
  assert_eq(failure(() => @async_io.duplex(capacity=0)).kind, InvalidInput)
  assert_eq(take.remaining(), 2L)
  assert_eq(@async_io.read_to_end(r), b"abcde")
  let (a, b) = @async_io.duplex(capacity=2)
  assert_eq(failure(() => b.read_shared(max_len=-1)).kind, InvalidInput)
  assert_eq(@async_io.AsyncWrite::poll_write(a, b"", offset=0, len=0), Some(0))
  @async_io.AsyncWrite::flush(a)
  assert_eq(@async_io.AsyncRead::read(b, []), 0)
  assert_eq(
    @async_io.AsyncWrite::write_shared(
      a,
      @buffer.SharedBytes::from_bytes(b"xy"),
    ),
    2,
  )
  @async_io.AsyncWrite::shutdown(a)
  assert_eq(failure(() => @async_io.write_all(a, b"z")).kind, Closed)
  assert_eq(@async_io.read_to_end(b), b"xy")
}

///|
async test "a pending ready-path copy cannot starve other tasks" {
  let input = @async_io.AsyncMemoryReader::new(Bytes::make(32768, b'!'))
  let sink = @async_io.AsyncMemoryWriter::new()
  @async.with_task_group(g => {
    let work = g.spawn(() => @async_io.copy(input, sink, buffer_size=1))
    @async.pause()
    let snapshot = sink.to_shared_bytes()
    assert_true(snapshot.len() > 0 && snapshot.len() < 32768)
    assert_eq(work.wait(), 32768L)
    assert_eq(snapshot.to_bytes(), Bytes::make(snapshot.len(), b'!'))
  })
}
