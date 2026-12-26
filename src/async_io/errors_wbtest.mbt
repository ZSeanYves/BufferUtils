///|
test "async runtime errors map to portable IoError categories" {
  for code in [2, 9999] {
    let cause = @os_error.OsError::from_errno(code, context="read")
    let wrapped = @runtime_io.ReaderError::TransportError(
      cause,
      context="reader",
    )
    guard map_async_error("read", wrapped) is @syncio.IoError::Io(failure) else {
      fail("expected structured I/O failure")
    }
    assert_eq(
      failure.kind,
      if code == 2 {
        @syncio.NotFound
      } else {
        @syncio.Backend
      },
    )
    assert_eq(failure.raw_code, code)
  }
  let closed = @syncio.io_error(@syncio.Closed, "close")
  let wrapped = @runtime_io.WriterError::TransportError(
    closed,
    context="writer",
  )
  guard map_async_error("close", wrapped) is @syncio.IoError::Io(failure) else {
    fail("expected preserved I/O failure")
  }
  assert_eq(failure.kind, @syncio.Closed)
}

///|
test "core async preserves retryable OS failures and reader limits" {
  let (denied, interrupted, blocked) = match @async.platform {
    Linux => (13, 4, 11)
    MacOS => (13, 4, 35)
    Windows => (5, 10004, 10035)
    @async_types.Platform::.. => return
  }
  for
    (code, kind) in [
      (denied, @syncio.PermissionDenied),
      (interrupted, @syncio.Interrupted),
      (blocked, @syncio.WouldBlock),
    ] {
    let cause = @os_error.OsError::from_errno(code, context="write")
    let wrapped = @runtime_io.WriterError::TransportError(
      cause,
      context="writer",
    )
    guard map_async_error("write", wrapped) is @syncio.IoError::Io(failure) else {
      fail("lost OS failure")
    }
    assert_eq(failure.kind, kind)
    assert_eq(failure.raw_code, code)
  }
  guard map_async_error("read", @runtime_io.ReaderError::UnexpectedEof)
    is @syncio.IoError::Io(eof) else {
    fail("lost EOF")
  }
  assert_eq(eof.kind, @syncio.UnexpectedEof)
  guard map_async_error("read", @runtime_io.ReaderError::LengthLimitExceeded)
    is @syncio.IoError::Io(limit) else {
    fail("lost reader limit")
  }
  assert_eq(limit.kind, @syncio.Unsupported)
}
