///|
test "wrapped Core transport errors preserve I/O status, path and raw code" {
  let missing = @os_error.from_errno(2, context="read")
  let transport = @binary.ReaderError::TransportError(
    missing,
    context="transport",
  )
  let err = runtime_error("fetch", transport, path="file")
  assert_eq(err.kind(), NotFound)
  assert_eq(err.path(), "file")
  assert_eq(err.context(), "read")
  assert_eq(err.raw_code(), 2)
  let inner = @io.io_error(StorageFull, "commit", progress=3)
  let writer = @binary.WriterError::TransportError(inner, context="write")
  assert_eq(runtime_error("flush", writer), inner)
  assert_eq(
    runtime_error("decode", @binary.ReaderError::MalformedText).kind(),
    InvalidData,
  )
  assert_eq(
    runtime_error("read", @binary.ReaderError::UnexpectedEof).kind(),
    UnexpectedEof,
  )
  assert_eq(
    runtime_error("read", @binary.ReaderError::LengthLimitExceeded).kind(),
    Unsupported,
  )
  assert_eq(runtime_error("custom", Failure::Failure("io")).kind(), Backend)
}
