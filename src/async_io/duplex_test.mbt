///|
async test "partial reads release exactly that many bytes of credit" {
  let (a, b) = @async_io.duplex(capacity=4)
  assert_eq(a.capacity(), 4)
  let src = b"__abcdef__"
  let part = @buffer.SharedBytes::from_bytes(src[2:8])
  assert_eq(@async_io.AsyncWrite::poll_write_shared(a, part), Some(4))
  let first = b.read_shared(max_len=1)
  assert_eq(first.to_bytes(), b"a")
  assert_true(physical_equal(first.as_bytes_view().data(), src))
  assert_eq(@async_io.AsyncWrite::poll_write_shared(a, part.suffix(4)), Some(1))
  assert_eq(@async_io.AsyncWrite::poll_write(a, b"!", offset=0, len=1), None)
  assert_eq(b.read_shared().to_bytes(), b"bcde")
  @async_io.write_all(a, b"x")
  @async_io.write_all(a, b"yz")
  @async_io.AsyncWrite::shutdown(a)
  assert_eq(@async_io.read_to_end(b), b"xyz")
  assert_true(b.read_shared().is_empty())
  @async_io.write_all(b, b"ok")
  let dst = FixedArray::make(4, b'_')
  assert_eq(
    @async_io.AsyncRead::poll_read(a, dst, offset=1, max_len=1),
    Some(1),
  )
  @async_io.AsyncRead::read_exact(a, dst, offset=2, len=1)
  assert_eq(dst[:], [b'_', b'o', b'k', b'_'])
}

///|
async test "a blocked write and a blocked copy are cancellable without a reader" {
  let (a, b) = @async_io.duplex(capacity=1)
  @async_io.write_all(a, b"x")
  @async.with_task_group(g => {
    let write = g.spawn(() => @async_io.write_all(a, b"y"))
    let copy = g.spawn(() => {
      @async_io.copy(@async_io.AsyncMemoryReader::new(b"z"), a)
    })
    @async.pause()
    assert_true(write.try_wait() is None && copy.try_wait() is None)
    write.cancel()
    copy.cancel()
    try write.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      e => raise e
    } noraise {
      _ => fail("write unexpectedly committed")
    }
    try copy.wait() catch {
      @async.WaitedTaskAlreadyCancelled => ()
      e => raise e
    } noraise {
      _ => fail("copy unexpectedly committed")
    }
  })
  @async_io.AsyncWrite::shutdown(a)
  assert_eq(@async_io.read_to_end(b), b"x")
}

///|
async test "close wakes blocked peers and repeated close is harmless" {
  let (a, b) = @async_io.duplex(capacity=1)
  @async_io.write_all(a, b"1")
  @async.with_task_group(g => {
    let waiting = g.spawn(() => {
      try @async_io.write_all(a, b"2") catch {
        @io.IoError::Io(f) => f.kind
        e => raise e
      } noraise {
        _ => fail("expected a broken pipe")
      }
    })
    let reader = g.spawn(() => @async_io.read_to_end(a))
    @async.pause()
    @async_io.AsyncClose::close(b)
    assert_eq(waiting.wait(), BrokenPipe)
    assert_eq(reader.wait(), b"")
  })
  @async_io.AsyncClose::close(b)
  assert_true(@async_io.AsyncClose::is_closed(b))
}
