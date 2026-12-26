///|
type NativeFileHandle

///|
type NativeMappedHandle

///|
type NativeSocketHandle

///|
#borrow(path)
extern "C" fn native_file_open_ffi(
  path : Bytes,
  length : Int32,
  mode : Int32,
) -> NativeFileHandle = "bufferutils_file_open"

///|
#borrow(handle)
extern "C" fn native_file_sync_ffi(
  handle : NativeFileHandle,
  data_only : Int32,
) -> Int32 = "bufferutils_file_sync"

///|
#borrow(handle, destination)
extern "C" fn native_file_read_ffi(
  handle : NativeFileHandle,
  destination : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> Int32 = "bufferutils_file_read"

///|
#borrow(handle, source)
extern "C" fn native_file_write_ffi(
  handle : NativeFileHandle,
  source : Bytes,
  offset : Int32,
  length : Int32,
) -> Int32 = "bufferutils_file_write"

///|
#borrow(handle, buffers, offsets, lengths)
extern "C" fn native_file_read_vectored_ffi(
  handle : NativeFileHandle,
  buffers : FixedArray[FixedArray[Byte]],
  offsets : FixedArray[Int32],
  lengths : FixedArray[Int32],
  count : Int32,
) -> Int32 = "bufferutils_file_read_vectored"

///|
#borrow(handle, buffers, offsets, lengths)
extern "C" fn native_file_write_vectored_ffi(
  handle : NativeFileHandle,
  buffers : FixedArray[Bytes],
  offsets : FixedArray[Int32],
  lengths : FixedArray[Int32],
  count : Int32,
) -> Int32 = "bufferutils_file_write_vectored"

///|
#borrow(handle)
extern "C" fn native_file_is_read_vectored_ffi(
  handle : NativeFileHandle,
) -> Int32 = "bufferutils_file_is_read_vectored"

///|
#borrow(handle)
extern "C" fn native_file_is_write_vectored_ffi(
  handle : NativeFileHandle,
) -> Int32 = "bufferutils_file_is_write_vectored"

///|
#borrow(handle)
extern "C" fn native_file_seek_ffi(
  handle : NativeFileHandle,
  offset : Int64,
  whence : Int32,
) -> Int64 = "bufferutils_file_seek"

///|
#borrow(handle)
extern "C" fn native_file_error_ffi(handle : NativeFileHandle) -> Int32 = "bufferutils_file_error"

///|
#borrow(handle)
extern "C" fn native_file_os_error_ffi(handle : NativeFileHandle) -> Int32 = "bufferutils_file_os_error"

///|
#borrow(handle)
extern "C" fn native_file_close_ffi(handle : NativeFileHandle) -> Int32 = "bufferutils_file_close"

///|
#borrow(handle)
extern "C" fn native_file_is_closed_ffi(handle : NativeFileHandle) -> Int32 = "bufferutils_file_is_closed"

///|
#borrow(path)
extern "C" fn native_mapped_open_ffi(
  path : Bytes,
  length : Int32,
) -> NativeMappedHandle = "bufferutils_mapped_open"

///|
#borrow(handle)
extern "C" fn native_mapped_slice_ffi(
  handle : NativeMappedHandle,
  start : Int32,
  length : Int32,
) -> NativeMappedHandle = "bufferutils_mapped_slice"

///|
#borrow(handle)
extern "C" fn native_mapped_len_ffi(handle : NativeMappedHandle) -> Int32 = "bufferutils_mapped_len"

///|
#borrow(handle)
extern "C" fn native_mapped_error_ffi(handle : NativeMappedHandle) -> Int32 = "bufferutils_mapped_error"

///|
#borrow(handle)
extern "C" fn native_mapped_os_error_ffi(handle : NativeMappedHandle) -> Int32 = "bufferutils_mapped_os_error"

///|
#borrow(handle)
extern "C" fn native_mapped_read_byte_ffi(
  handle : NativeMappedHandle,
  index : Int32,
) -> Int32 = "bufferutils_mapped_read_byte"

///|
#borrow(handle, destination)
extern "C" fn native_mapped_read_into_ffi(
  handle : NativeMappedHandle,
  start : Int32,
  destination : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> Int32 = "bufferutils_mapped_read_into"

///|
#borrow(file, view)
extern "C" fn native_file_write_mapped_ffi(
  file : NativeFileHandle,
  view : NativeMappedHandle,
  offset : Int32,
  len : Int32,
) -> Int32 = "bufferutils_file_write_mapped"

///|
#borrow(socket, view)
extern "C" fn native_tcp_write_mapped_ffi(
  socket : NativeSocketHandle,
  view : NativeMappedHandle,
  offset : Int32,
  len : Int32,
) -> Int32 = "bufferutils_tcp_write_mapped"

///|
#borrow(handle)
extern "C" fn native_mapped_find_ffi(
  handle : NativeMappedHandle,
  value : Int32,
) -> Int32 = "bufferutils_mapped_find"

///|
#borrow(handle)
extern "C" fn native_mapped_close_ffi(handle : NativeMappedHandle) -> Int32 = "bufferutils_mapped_close"

///|
#borrow(handle)
extern "C" fn native_mapped_is_closed_ffi(handle : NativeMappedHandle) -> Int32 = "bufferutils_mapped_is_closed"

///|
#borrow(host)
extern "C" fn native_tcp_connect_ffi(
  host : Bytes,
  host_length : Int32,
  port : Int32,
) -> NativeSocketHandle = "bufferutils_tcp_connect"

///|
#borrow(host)
extern "C" fn native_tcp_listen_ffi(
  host : Bytes,
  host_length : Int32,
  port : Int32,
) -> NativeSocketHandle = "bufferutils_tcp_listen"

///|
#borrow(listener)
extern "C" fn native_tcp_accept_ffi(
  listener : NativeSocketHandle,
) -> NativeSocketHandle = "bufferutils_tcp_accept"

///|
#borrow(listener)
extern "C" fn native_tcp_local_port_ffi(listener : NativeSocketHandle) -> Int32 = "bufferutils_tcp_local_port"

///|
#borrow(socket)
extern "C" fn native_tcp_peer_port_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_peer_port"

///|
#borrow(socket)
extern "C" fn native_tcp_local_host_ffi(socket : NativeSocketHandle) -> Bytes = "bufferutils_tcp_local_host"

///|
#borrow(socket)
extern "C" fn native_tcp_peer_host_ffi(socket : NativeSocketHandle) -> Bytes = "bufferutils_tcp_peer_host"

///|
#borrow(socket)
extern "C" fn native_tcp_local_family_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_local_family"

///|
#borrow(socket)
extern "C" fn native_tcp_peer_family_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_peer_family"

///|
#borrow(socket, destination)
extern "C" fn native_tcp_read_ffi(
  socket : NativeSocketHandle,
  destination : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> Int32 = "bufferutils_tcp_read"

///|
#borrow(socket, source)
extern "C" fn native_tcp_write_ffi(
  socket : NativeSocketHandle,
  source : Bytes,
  offset : Int32,
  length : Int32,
) -> Int32 = "bufferutils_tcp_write"

///|
#borrow(socket, buffers, offsets, lengths)
extern "C" fn native_tcp_read_vectored_ffi(
  socket : NativeSocketHandle,
  buffers : FixedArray[FixedArray[Byte]],
  offsets : FixedArray[Int32],
  lengths : FixedArray[Int32],
  count : Int32,
) -> Int32 = "bufferutils_tcp_read_vectored"

///|
#borrow(socket, buffers, offsets, lengths)
extern "C" fn native_tcp_write_vectored_ffi(
  socket : NativeSocketHandle,
  buffers : FixedArray[Bytes],
  offsets : FixedArray[Int32],
  lengths : FixedArray[Int32],
  count : Int32,
) -> Int32 = "bufferutils_tcp_write_vectored"

///|
#borrow(socket)
extern "C" fn native_tcp_is_read_vectored_ffi(
  socket : NativeSocketHandle,
) -> Int32 = "bufferutils_tcp_is_read_vectored"

///|
#borrow(socket)
extern "C" fn native_tcp_is_write_vectored_ffi(
  socket : NativeSocketHandle,
) -> Int32 = "bufferutils_tcp_is_write_vectored"

///|
#borrow(socket)
extern "C" fn native_tcp_close_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_close"

///|
#borrow(socket)
extern "C" fn native_tcp_shutdown_ffi(
  socket : NativeSocketHandle,
  how : Int32,
) -> Int32 = "bufferutils_tcp_shutdown"

///|
#borrow(socket)
extern "C" fn native_tcp_timeout_ffi(
  socket : NativeSocketHandle,
  read_ms : Int32,
  write_ms : Int32,
) -> Int32 = "bufferutils_tcp_timeout"

///|
#borrow(socket)
extern "C" fn native_tcp_read_timeout_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_read_timeout"

///|
#borrow(socket)
extern "C" fn native_tcp_write_timeout_ffi(
  socket : NativeSocketHandle,
) -> Int32 = "bufferutils_tcp_write_timeout"

///|
#borrow(socket)
extern "C" fn native_tcp_is_closed_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_is_closed"

///|
#borrow(socket)
extern "C" fn native_tcp_error_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_error"

///|
#borrow(socket)
extern "C" fn native_tcp_os_error_ffi(socket : NativeSocketHandle) -> Int32 = "bufferutils_tcp_os_error"
