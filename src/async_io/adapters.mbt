///|
fn check_range(
  size : Int32,
  offset : Int32,
  len : Int32,
  operation : String,
) -> Unit raise @syncio.IoError {
  if offset < 0 || len < 0 || offset > size - len {
    raise @syncio.io_error(@syncio.InvalidInput, operation)
  }
}

///|
/// Core rejects empty destinations. BufferUtils treats a valid empty read as
/// a no-op, including for a stream with unread data in its controller.
async fn[R : @runtime_io.BinaryReader] read_into(
  reader : R,
  destination : FixedArray[Byte],
  offset : Int32,
  max_len : Int32,
  operation : String,
) -> Int32 {
  check_range(destination.length(), offset, max_len, operation)
  if max_len == 0 {
    return 0
  }
  @runtime_io.BinaryReader::read_into(
    reader,
    destination.mut_view(start=offset, end=offset + max_len),
  ) catch {
    err => raise map_async_error(operation, err)
  }
}

///|
pub impl AsyncRead for @fs.File with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  read_into(self, destination, offset, max_len, "async file read")
}

///|
/// Only for unbuffered core File, FileView and Tcp. BinaryWriter::write
/// retries internally and cannot report a short write to our caller.
async fn[W : @runtime_io.BinaryWriter] write_once(
  writer : W,
  source : Bytes,
  offset : Int32,
  len : Int32,
  operation : String,
) -> Int32 {
  check_range(source.length(), offset, len, operation)
  if len == 0 {
    return 0
  }
  @runtime_io.BinaryWriterImpl::raw_write_impl(writer, source, offset~, len~) catch {
    err => raise map_async_error(operation, err)
  }
}

///|
pub impl AsyncWrite for @fs.File with fn write(self, source, offset~, len~) {
  write_once(self, source, offset, len, "async file write")
}

///|
pub impl AsyncWrite for @fs.File with fn flush(self) {
  self.sync() catch {
    err => raise map_async_error("async file flush", err)
  }
}

///|
pub impl AsyncRead for @socket.Tcp with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  read_into(self, destination, offset, max_len, "async tcp read")
}

///|
pub impl AsyncWrite for @socket.Tcp with fn write(self, source, offset~, len~) {
  write_once(self, source, offset, len, "async tcp write")
}

///|
pub impl AsyncWrite for @socket.Tcp with fn flush(_self) {
  ()
}

///|
pub impl AsyncWrite for @socket.Tcp with fn shutdown(self) {
  let status = async_tcp_shutdown_ffi(self.fd(), 1)
  if status != 0 {
    raise @syncio.io_error(
      @syncio.Backend,
      "async tcp shutdown",
      raw_code=status,
      message="runtime TCP write-half shutdown failed",
    )
  }
}

///|
async fn open_file(
  path : StringView,
  mode~ : @fs.Mode,
  create_mode~ : @fs.CreateMode = @fs.OpenExisting,
) -> @fs.File {
  @fs.open(path, mode~, create_mode~) catch {
    err => raise map_async_error("async file open", err)
  }
}

///|
/// A file adapter with an explicit offset independent from the runtime stream.
pub struct AsyncFile {
  file : @fs.File
  mut position : Int64
  mut closed : Bool
}

///|
pub async fn AsyncFile::open_read(path : StringView) -> AsyncFile {
  { file: open_file(path, mode=@fs.ReadOnly), position: 0L, closed: false, }
}

///|
pub async fn AsyncFile::create(path : StringView) -> AsyncFile {
  {
    file: open_file(path, mode=@fs.ReadWrite, create_mode=@fs.CreateOrTruncate),
    position: 0L,
    closed: false,
  }
}

///|
pub impl AsyncRead for AsyncFile with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async file read")
  }
  let count = read_into(
    self.file.at(self.position),
    destination,
    offset,
    max_len,
    "async file read_at",
  )
  self.position += count.to_int64()
  count
}

///|
pub impl AsyncWrite for AsyncFile with fn write(self, source, offset~, len~) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async file write")
  }
  let count = write_once(
    self.file.at(self.position),
    source,
    offset,
    len,
    "async file write_at",
  )
  self.position += count.to_int64()
  count
}

///|
pub impl AsyncWrite for AsyncFile with fn flush(self) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async file flush")
  }
  AsyncWrite::flush(self.file)
}

///|
pub impl AsyncSeek for AsyncFile with fn seek(self, from) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async file seek")
  }
  let target = match from {
    Start(offset) => offset
    Current(offset) => self.position + offset
    End(offset) => {
      let size = self.file.size() catch {
        err => raise map_async_error("async file size", err)
      }
      size + offset
    }
  }
  if target < 0L {
    raise @syncio.io_error(@syncio.InvalidInput, "async file seek")
  }
  self.position = target
  target
}

///|
pub impl AsyncSeek for AsyncFile with fn stream_position(self) {
  AsyncSeek::seek(self, Current(0L))
}

///|
pub impl AsyncClose for AsyncFile with fn close(self) {
  if !self.closed {
    self.file.close()
    self.closed = true
  }
}

///|
pub impl AsyncClose for AsyncFile with fn is_closed(self) {
  self.closed
}

///|
/// A runtime TCP adapter with deterministic close state.
pub struct AsyncTcpStream {
  stream : @socket.Tcp
  mut closed : Bool
}

///|
pub async fn AsyncTcpStream::connect(
  host : StringView,
  port : Int32,
) -> AsyncTcpStream {
  if port < 0 || port > 65535 {
    raise @syncio.io_error(@syncio.InvalidInput, "async tcp connect")
  }
  let stream = @socket.Tcp::connect_to_host(host, port=port.to_uint16()) catch {
    err => raise map_async_error("async tcp connect", err)
  }
  { stream, closed: false, }
}

///|
pub impl AsyncRead for AsyncTcpStream with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async tcp read")
  }
  AsyncRead::read(self.stream, destination, offset~, max_len~)
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn write(
  self,
  source,
  offset~,
  len~,
) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async tcp write")
  }
  AsyncWrite::write(self.stream, source, offset~, len~)
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn flush(_self) {
  ()
}

///|
pub impl AsyncWrite for AsyncTcpStream with fn shutdown(self) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async tcp shutdown")
  }
  AsyncWrite::shutdown(self.stream)
}

///|
pub impl AsyncClose for AsyncTcpStream with fn close(self) {
  if !self.closed {
    self.stream.close()
    self.closed = true
  }
}

///|
pub impl AsyncClose for AsyncTcpStream with fn is_closed(self) {
  self.closed
}

///|
/// A runtime TCP listener that yields close-aware stream adapters.
pub struct AsyncTcpListener {
  server : @socket.TcpServer
  mut closed : Bool
}

///|
pub async fn AsyncTcpListener::bind(address : String) -> AsyncTcpListener {
  let addr = @socket.Addr::parse(address) catch {
    err =>
      raise @syncio.io_error(
        @syncio.InvalidInput,
        "async tcp bind",
        message=err.to_string(),
      )
  }
  let server = @socket.TcpServer(addr) catch {
    err => raise map_async_error("async tcp bind", err)
  }
  { server, closed: false, }
}

///|
pub fn AsyncTcpListener::local_port(self : AsyncTcpListener) -> Int32 {
  self.server.local_addr().port.to_int()
}

///|
pub async fn AsyncTcpListener::accept(
  self : AsyncTcpListener,
) -> AsyncTcpStream {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async tcp accept")
  }
  let stream = self.server.accept() catch {
    err => raise map_async_error("async tcp accept", err)
  }
  { stream, closed: false, }
}

///|
pub impl AsyncClose for AsyncTcpListener with fn close(self) {
  if !self.closed {
    self.server.close()
    self.closed = true
  }
}

///|
pub impl AsyncClose for AsyncTcpListener with fn is_closed(self) {
  self.closed
}
