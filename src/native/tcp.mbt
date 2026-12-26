///|
#derive(Eq, @debug.Debug)
pub(all) enum SocketAddressFamily {
  Ipv4
  Ipv6
}

///|
/// A numeric endpoint returned by the operating system.
#derive(Eq, @debug.Debug)
pub(all) struct SocketAddress {
  family : SocketAddressFamily
  host : String
  port : Int32
}

///|
#borrow(name, status)
extern "c" fn open_tcp(
  name : Bytes,
  port : Int32,
  listen : Bool,
  status : FixedArray[Int32],
) -> Handle = "bu_tcp_open"

///|
#borrow(h, status)
extern "c" fn accept_tcp(h : Handle, status : FixedArray[Int32]) -> Handle = "bu_accept"

///|
#borrow(h, text, info)
extern "c" fn address(
  h : Handle,
  peer : Bool,
  text : FixedArray[Byte],
  info : FixedArray[Int32],
) -> Int32 = "bu_address"

///|
#borrow(h)
extern "c" fn shutdown(h : Handle, how : Int32) -> Int32 = "bu_shutdown"

///|
#borrow(h)
extern "c" fn set_timeouts(h : Handle, rx : Int32, tx : Int32) -> Int32 = "bu_timeouts"

///|
#borrow(h)
extern "c" fn get_timeout(h : Handle, writing : Bool) -> Int32 = "bu_get_timeout"

///|
fn tcp(host : String, port : Int32, listen : Bool) -> Handle raise @io.IoError {
  @platform.check_port(port)
  let op = if listen { "bind" } else { "connect" }
  let status : FixedArray[Int32] = [0]
  let handle = open_tcp(c_name(host, op), port, listen, status)
  check(status[0], op, host)
  handle
}

///|
fn Handle::address(
  self : Handle,
  peer : Bool,
) -> SocketAddress raise @io.IoError {
  let buf = FixedArray::make(46, b'\x00')
  let info : FixedArray[Int32] = [0, 0, 0]
  let op = if peer { "peer_addr" } else { "local_addr" }
  check(address(self, peer, buf, info), op, "")
  let host = @utf8.decode_lossy(buf.unsafe_reinterpret_as_bytes()[:info[2]])
  { family: if info[0] == 4 { Ipv4 } else { Ipv6 }, host, port: info[1], }
}

///|
/// A blocking TCP server. Port zero asks the OS to choose a free port.
struct NativeTcpListener {
  handle : Handle
  host : String
}

///|
pub fn NativeTcpListener::bind(
  host : String,
  port : Int32,
) -> NativeTcpListener raise @io.IoError {
  { handle: tcp(host, port, true), host, }
}

///|
pub fn NativeTcpListener::local_addr(
  self : NativeTcpListener,
) -> SocketAddress raise @io.IoError {
  self.handle.address(false)
}

///|
pub fn NativeTcpListener::local_port(
  self : NativeTcpListener,
) -> Int32 raise @io.IoError {
  self.local_addr().port
}

///|
pub fn NativeTcpListener::accept(
  self : NativeTcpListener,
) -> NativeTcpStream raise @io.IoError {
  let status : FixedArray[Int32] = [0]
  let handle = accept_tcp(self.handle, status)
  check(status[0], "accept", self.host)
  { handle, host: self.host, }
}

///|
pub impl @io.Close for NativeTcpListener with fn close(self) {
  self.handle.close(self.host)
}

///|
pub impl @io.Close for NativeTcpListener with fn is_closed(self) {
  self.handle.is_closed()
}

///|
/// A connected, unbuffered TCP socket. Reads and writes may be short.
struct NativeTcpStream {
  handle : Handle
  host : String
}

///|
pub fn NativeTcpStream::connect(
  host : String,
  port : Int32,
) -> NativeTcpStream raise @io.IoError {
  { handle: tcp(host, port, false), host, }
}

///|
pub fn NativeTcpStream::local_addr(
  self : NativeTcpStream,
) -> SocketAddress raise @io.IoError {
  self.handle.address(false)
}

///|
pub fn NativeTcpStream::peer_addr(
  self : NativeTcpStream,
) -> SocketAddress raise @io.IoError {
  self.handle.address(true)
}

///|
pub fn NativeTcpStream::local_port(
  self : NativeTcpStream,
) -> Int32 raise @io.IoError {
  self.local_addr().port
}

///|
pub fn NativeTcpStream::peer_port(
  self : NativeTcpStream,
) -> Int32 raise @io.IoError {
  self.peer_addr().port
}

///|
/// Timeouts in milliseconds. Zero disables the corresponding timeout.
/// The OS may round positive values to its timer granularity.
pub fn NativeTcpStream::set_timeouts(
  self : NativeTcpStream,
  read_ms : Int32,
  write_ms : Int32,
) -> Unit raise @io.IoError {
  guard read_ms >= 0 && write_ms >= 0 else {
    raise @io.io_error(InvalidInput, "set_timeouts")
  }
  check(set_timeouts(self.handle, read_ms, write_ms), "set_timeouts", self.host)
}

///|
fn NativeTcpStream::timeout(
  self : NativeTcpStream,
  writing : Bool,
) -> Int32? raise @io.IoError {
  let ms = count(get_timeout(self.handle, writing), "get_timeout", self.host)
  if ms == 0 {
    None
  } else {
    Some(ms)
  }
}

///|
pub fn NativeTcpStream::read_timeout_ms(
  self : NativeTcpStream,
) -> Int32? raise @io.IoError {
  self.timeout(false)
}

///|
pub fn NativeTcpStream::write_timeout_ms(
  self : NativeTcpStream,
) -> Int32? raise @io.IoError {
  self.timeout(true)
}

///|
pub fn NativeTcpStream::shutdown_read(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  check(shutdown(self.handle, 0), "shutdown_read", self.host)
}

///|
pub fn NativeTcpStream::shutdown_write(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  check(shutdown(self.handle, 1), "shutdown_write", self.host)
}

///|
pub fn NativeTcpStream::shutdown_both(
  self : NativeTcpStream,
) -> Unit raise @io.IoError {
  check(shutdown(self.handle, 2), "shutdown_both", self.host)
}

///|
pub impl @io.Read for NativeTcpStream with fn read(self, dst, offset, len) {
  self.handle.read(dst, offset, len, self.host)
}

///|
pub impl @io.Write for NativeTcpStream with fn write(self, src, offset, len) {
  self.handle.write(src, offset, len, self.host)
}

///|
pub impl @io.Read for NativeTcpStream with fn is_read_vectored(_) {
  true
}

///|
pub impl @io.Write for NativeTcpStream with fn is_write_vectored(_) {
  true
}

///|
pub impl @io.Read for NativeTcpStream with fn read_vectored(self, dst) {
  self.handle.readv(dst, self.host)
}

///|
pub impl @io.Write for NativeTcpStream with fn write_vectored(self, src) {
  self.handle.writev(src, self.host)
}

///|
pub impl @io.Write for NativeTcpStream with fn flush(_) {
  ()
}

///|
pub impl @io.Close for NativeTcpStream with fn close(self) {
  self.handle.close(self.host)
}

///|
pub impl @io.Close for NativeTcpStream with fn is_closed(self) {
  self.handle.is_closed()
}
