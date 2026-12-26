///|
/// Performs a platform half-close without copying or taking ownership of the
/// runtime socket. `how = 1` means write-half shutdown.
#borrow(fd)
extern "C" fn async_tcp_shutdown_ffi(
  fd : @async_types.Fd,
  how : Int32,
) -> Int32 = "bufferutils_async_tcp_shutdown"

///|
#borrow(source, destination)
extern "C" fn prepare_copy_ffi(
  source : @async_types.Fd,
  destination : @async_types.Fd,
) -> Int32 = "bufferutils_prepare_copy"

///|
extern "C" fn retry_kind_ffi(code : Int32) -> Int32 = "bufferutils_async_retry_kind"
