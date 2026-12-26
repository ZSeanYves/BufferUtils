///|
/// A TCP connection with independent read and write lifetimes.
struct AsyncTcpStream {
  mut tcp : @socket.Tcp?
  mut write_closed : Bool
}

///|
pub async fn AsyncTcpStream::connect(
  host : StringView,
  port : Int32,
) -> AsyncTcpStream {
  @platform.check_name(host, "connect")
  @platform.check_port(port)
  let tcp = @socket.Tcp::connect_to_host(host, port=port.to_uint16()) catch {
    e => raise runtime_error("connect", e)
  }
  { tcp: Some(tcp), write_closed: false, }
}

///|
fn AsyncTcpStream::open(self : AsyncTcpStream) -> @socket.Tcp raise @io.IoError {
  guard self.tcp is Some(tcp) else { raise @io.io_error(Closed, "tcp") }
  tcp
}

///|
pub impl AsyncRead for AsyncTcpStream with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  AsyncRead::read(self.open(), dst, offset~, max_len~)
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn write(self, src, offset~, len~) {
  if self.write_closed {
    raise @io.io_error(Closed, "tcp.write")
  }
  AsyncWrite::write(self.open(), src, offset~, len~)
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn flush(_) {
  ()
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn is_write_cancel_safe(_) {
  true
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn shutdown(self) {
  let conn = self.open()
  if !self.write_closed {
    AsyncWrite::shutdown(conn)
    self.write_closed = true
  }
}

///|
pub impl AsyncClose for AsyncTcpStream with fn close(self) {
  if self.tcp is Some(tcp) {
    self.tcp = None
    tcp.close()
  }
}

///|
pub impl AsyncClose for AsyncTcpStream with fn is_closed(self) {
  self.tcp is None
}

///|
struct AsyncTcpListener {
  mut server : @socket.TcpServer?
  port : Int32
}

///|
pub async fn AsyncTcpListener::bind(address : String) -> AsyncTcpListener {
  @platform.check_name(address, "bind")
  let endpoint = @socket.Addr::parse(address) catch {
    _ => raise @io.io_error(InvalidInput, "bind")
  }
  let server = @socket.TcpServer(endpoint) catch {
    e => raise runtime_error("bind", e)
  }
  { server: Some(server), port: server.local_addr().port.to_int(), }
}

///|
pub fn AsyncTcpListener::local_port(self : AsyncTcpListener) -> Int32 {
  self.port
}

///|
pub async fn AsyncTcpListener::accept(
  self : AsyncTcpListener,
) -> AsyncTcpStream {
  guard self.server is Some(server) else {
    raise @io.io_error(Closed, "accept")
  }
  let peer = server.accept() catch { e => raise runtime_error("accept", e) }
  { tcp: Some(peer), write_closed: false, }
}

///|
pub impl AsyncClose for AsyncTcpListener with fn close(self) {
  if self.server is Some(server) {
    self.server = None
    server.close()
  }
}

///|
pub impl AsyncClose for AsyncTcpListener with fn is_closed(self) {
  self.server is None
}
