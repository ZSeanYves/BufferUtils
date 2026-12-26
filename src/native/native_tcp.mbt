///|
fn native_host(host : String) -> Bytes raise @io.IoError {
  if host == "" {
    raise @io.io_error(@io.InvalidInput, "tcp", message="host is empty")
  }
  @utf8.encode(host)
}

///|
/// Portable IP address family returned by native sockets.
#derive(Eq, @debug.Debug)
pub(all) enum SocketAddressFamily {
  Ipv4
  Ipv6
}

///|
/// Numeric native socket address.
///
/// `family` identifies IPv4 or IPv6, `host` is the numeric address text, and
/// `port` is the local or peer TCP port.
#derive(Eq, @debug.Debug)
pub(all) struct SocketAddress {
  family : SocketAddressFamily
  host : String
  port : Int32
}

///|
fn socket_address(
  handle : NativeSocketHandle,
  peer : Bool,
  context : String,
) -> SocketAddress raise @io.IoError {
  let family_code = if peer {
    native_tcp_peer_family_ffi(handle)
  } else {
    native_tcp_local_family_ffi(handle)
  }
  if family_code < 0 {
    raise native_error(context, "", -family_code)
  }
  let family = match family_code {
    4 => SocketAddressFamily::Ipv4
    6 => SocketAddressFamily::Ipv6
    _ => raise @io.io_error(@io.Unsupported, context)
  }
  let port = if peer {
    native_tcp_peer_port_ffi(handle)
  } else {
    native_tcp_local_port_ffi(handle)
  }
  if port < 0 {
    raise native_error(context, "", -port)
  }
  let encoded = if peer {
    native_tcp_peer_host_ffi(handle)
  } else {
    native_tcp_local_host_ffi(handle)
  }
  if encoded.is_empty() {
    raise native_error(context, "", 1)
  }
  let host = @utf8.decode(encoded[:]) catch {
    _ => raise @io.io_error(@io.InvalidData, context)
  }
  { family, host, port, }
}

///|
/// A blocking native TCP byte stream.
pub struct NativeTcpStream {
  host : String
  port : Int32
  handle : NativeSocketHandle
}

///|
pub fn NativeTcpStream::connect(
  host : String,
  port : Int32,
) -> NativeTcpStream raise @io.IoError {
  let encoded = native_host(host)
  let handle = native_tcp_connect_ffi(encoded, encoded.length(), port)
  if native_tcp_is_closed_ffi(handle) != 0 {
    raise native_error(
      "tcp connect",
      host,
      native_tcp_error_ffi(handle),
      raw_code=native_tcp_os_error_ffi(handle),
    )
  }
  { host, port, handle, }
}

///|
pub impl @io.Read for NativeTcpStream with fn read(self, dst, offset, length) {
  if offset < 0 || length < 0 || offset > dst.length() - length {
    raise @io.io_error(@io.InvalidInput, "tcp read", path=self.host)
  }
  if length == 0 {
    return 0
  }
  let count = native_tcp_read_ffi(self.handle, dst, offset, length)
  if count < 0 {
    raise native_error(
      "tcp read",
      self.host,
      -count,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  count
}

///|
/// Native fixed-array reads avoid allocating a scratch buffer per syscall.
pub impl @io.Read for NativeTcpStream with fn read_fixed(
  self,
  destination,
  offset,
  max_len,
) {
  if offset < 0 || max_len < 0 || offset > destination.length() - max_len {
    raise @io.io_error(@io.InvalidInput, "tcp read", path=self.host)
  }
  if max_len == 0 {
    return 0
  }
  let count = native_tcp_read_ffi(self.handle, destination, offset, max_len)
  if count < 0 {
    raise native_error(
      "tcp read",
      self.host,
      -count,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  count
}

///|
pub impl @io.Read for NativeTcpStream with fn read_vectored(self, destinations) {
  let (buffers, offsets, lengths, count) = read_vectors(destinations)
  let result = native_tcp_read_vectored_ffi(
    self.handle,
    buffers,
    offsets,
    lengths,
    count,
  )
  if result < 0 {
    raise native_error(
      "tcp read_vectored",
      self.host,
      -result,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  result
}

///|
pub impl @io.Read for NativeTcpStream with fn is_read_vectored(self) {
  native_tcp_is_read_vectored_ffi(self.handle) != 0
}

///|
pub impl @io.Write for NativeTcpStream with fn write(self, src, offset, length) {
  if offset < 0 || length < 0 || offset > src.length() - length {
    raise @io.io_error(@io.InvalidInput, "tcp write", path=self.host)
  }
  if length == 0 {
    return 0
  }
  let count = native_tcp_write_ffi(self.handle, src, offset, length)
  if count < 0 {
    raise native_error(
      "tcp write",
      self.host,
      -count,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  count
}

///|
/// Send one range directly from a mapping. The mapping cursor is unchanged,
/// and the caller must handle short writes as with Write::write.
pub fn NativeTcpStream::write_mapped(
  self : NativeTcpStream,
  source : MappedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Int32 raise @io.IoError {
  let n = native_tcp_write_mapped_ffi(self.handle, source.handle, offset, len)
  if n < 0 {
    raise native_error(
      "tcp write_mapped",
      self.host,
      -n,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  n
}

///|
pub impl @io.Write for NativeTcpStream with fn write_vectored(self, sources) {
  let (buffers, offsets, lengths, count) = write_vectors(sources)
  let result = native_tcp_write_vectored_ffi(
    self.handle,
    buffers,
    offsets,
    lengths,
    count,
  )
  if result < 0 {
    raise native_error(
      "tcp write_vectored",
      self.host,
      -result,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  result
}

///|
pub impl @io.Write for NativeTcpStream with fn is_write_vectored(self) {
  native_tcp_is_write_vectored_ffi(self.handle) != 0
}

///|
pub impl @io.Write for NativeTcpStream with fn flush(_self) {
  ()
}

///|
pub fn NativeTcpStream::shutdown_read(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  let status = native_tcp_shutdown_ffi(self.handle, 0)
  if status != 0 {
    raise native_error(
      "tcp shutdown_read",
      self.host,
      status,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
}

///|
pub fn NativeTcpStream::shutdown_write(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  let status = native_tcp_shutdown_ffi(self.handle, 1)
  if status != 0 {
    raise native_error(
      "tcp shutdown_write",
      self.host,
      status,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
}

///|
pub fn NativeTcpStream::shutdown_both(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  let status = native_tcp_shutdown_ffi(self.handle, 2)
  if status != 0 {
    raise native_error(
      "tcp shutdown_both",
      self.host,
      status,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
}

///|
pub fn NativeTcpStream::set_timeouts(
  self : NativeTcpStream,
  read_ms : Int32,
  write_ms : Int32,
) -> Unit raise @io.IoError {
  if read_ms < 0 || write_ms < 0 {
    raise @io.io_error(@io.InvalidInput, "tcp timeout", path=self.host)
  }
  let status = native_tcp_timeout_ffi(self.handle, read_ms, write_ms)
  if status != 0 {
    raise native_error("tcp timeout", self.host, status)
  }
}

///|
pub fn NativeTcpStream::read_timeout_ms(
  self : NativeTcpStream,
) -> Int32? raise @io.IoError {
  let timeout = native_tcp_read_timeout_ffi(self.handle)
  if timeout < 0 {
    raise native_error("tcp read_timeout", self.host, -timeout)
  }
  if timeout == 0 {
    None
  } else {
    Some(timeout)
  }
}

///|
pub fn NativeTcpStream::write_timeout_ms(
  self : NativeTcpStream,
) -> Int32? raise @io.IoError {
  let timeout = native_tcp_write_timeout_ffi(self.handle)
  if timeout < 0 {
    raise native_error("tcp write_timeout", self.host, -timeout)
  }
  if timeout == 0 {
    None
  } else {
    Some(timeout)
  }
}

///|
pub fn NativeTcpStream::local_addr(
  self : NativeTcpStream,
) -> SocketAddress raise @io.IoError {
  socket_address(self.handle, false, "tcp local_addr")
}

///|
pub fn NativeTcpStream::peer_addr(
  self : NativeTcpStream,
) -> SocketAddress raise @io.IoError {
  socket_address(self.handle, true, "tcp peer_addr")
}

///|
pub fn NativeTcpStream::local_port(
  self : NativeTcpStream,
) -> Int32 raise @io.IoError {
  let port = native_tcp_local_port_ffi(self.handle)
  if port < 0 {
    raise native_error("tcp local_port", self.host, -port)
  }
  port
}

///|
pub fn NativeTcpStream::peer_port(
  self : NativeTcpStream,
) -> Int32 raise @io.IoError {
  let port = native_tcp_peer_port_ffi(self.handle)
  if port < 0 {
    raise native_error("tcp peer_port", self.host, -port)
  }
  port
}

///|
pub impl @io.Close for NativeTcpStream with fn close(self) {
  let status = native_tcp_close_ffi(self.handle)
  if status != 0 {
    raise native_error(
      "tcp close",
      self.host,
      status,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
}

///|
pub impl @io.Close for NativeTcpStream with fn is_closed(self) {
  native_tcp_is_closed_ffi(self.handle) != 0
}

///|
/// A blocking native TCP listener.
pub struct NativeTcpListener {
  host : String
  handle : NativeSocketHandle
}

///|
pub fn NativeTcpListener::bind(
  host : String,
  port : Int32,
) -> NativeTcpListener raise @io.IoError {
  let encoded = native_host(host)
  let handle = native_tcp_listen_ffi(encoded, encoded.length(), port)
  if native_tcp_is_closed_ffi(handle) != 0 {
    raise native_error(
      "tcp bind",
      host,
      native_tcp_error_ffi(handle),
      raw_code=native_tcp_os_error_ffi(handle),
    )
  }
  { host, handle, }
}

///|
pub fn NativeTcpListener::local_port(
  self : NativeTcpListener,
) -> Int32 raise @io.IoError {
  let port = native_tcp_local_port_ffi(self.handle)
  if port < 0 {
    raise native_error(
      "tcp local_port",
      self.host,
      -port,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
  port
}

///|
pub fn NativeTcpListener::local_addr(
  self : NativeTcpListener,
) -> SocketAddress raise @io.IoError {
  socket_address(self.handle, false, "tcp local_addr")
}

///|
pub fn NativeTcpListener::accept(
  self : NativeTcpListener,
) -> NativeTcpStream raise @io.IoError {
  let handle = native_tcp_accept_ffi(self.handle)
  if native_tcp_is_closed_ffi(handle) != 0 {
    raise native_error(
      "tcp accept",
      self.host,
      native_tcp_error_ffi(handle),
      raw_code=native_tcp_os_error_ffi(handle),
    )
  }
  { host: self.host, port: self.local_port(), handle, }
}

///|
pub impl @io.Close for NativeTcpListener with fn close(self) {
  let status = native_tcp_close_ffi(self.handle)
  if status != 0 {
    raise native_error(
      "tcp listener close",
      self.host,
      status,
      raw_code=native_tcp_os_error_ffi(self.handle),
    )
  }
}

///|
pub impl @io.Close for NativeTcpListener with fn is_closed(self) {
  native_tcp_is_closed_ffi(self.handle) != 0
}
