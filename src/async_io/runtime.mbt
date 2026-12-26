///|
/// Unwrap Core transport errors without turning cancellation into an I/O error.
fn runtime_error(
  op : String,
  error : Error,
  path~ : String = "",
) -> @io.IoError {
  match error {
    @io.IoError::Io(_) as e => e
    @binary.ReaderError::TransportError(cause, ..)
    | @binary.WriterError::TransportError(cause, ..) =>
      runtime_error(op, cause, path~)
    @binary.ReaderError::UnexpectedEof => @io.io_error(UnexpectedEof, op, path~)
    @binary.ReaderError::LengthLimitExceeded =>
      @io.io_error(Unsupported, op, path~)
    @binary.ReaderError::MalformedText => @io.io_error(InvalidData, op, path~)
    @os_error.OsError::OsError(tag, raw_code~, context~) => {
      let kind : @io.IoErrorKind = match tag {
        NotFound | NotDirectory => NotFound
        AccessDenied => PermissionDenied
        AlreadyExists => AlreadyExists
        ConnectionRefused => ConnectionRefused
        OperationNotSupported => Unsupported
        _ => @platform.kind(raw_code)
      }
      @io.io_error(
        kind,
        op,
        path~,
        raw_code~,
        context~,
        message=error.to_string(),
      )
    }
    _ => @io.io_error(Backend, op, path~, message=error.to_string())
  }
}

///|
/// Respect any bytes prefetched by Core. An empty read must not wait for input.
async fn[R : @binary.BinaryReader] runtime_read(
  r : R,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32 {
  @io.check_range(dst.length(), offset, len, "read")
  if len == 0 {
    return 0
  }
  @binary.BinaryReader::read_into(
    r,
    dst.mut_view(start=offset, end=offset + len),
  ) catch {
    e => raise runtime_error("read", e)
  }
}

///|
/// Use only for Core's unbuffered file and TCP handles. The higher-level
/// write consumes the entire input and hides the short-write boundary.
async fn[W : @binary.BinaryWriter] runtime_write(
  w : W,
  src : Bytes,
  offset : Int32,
  len : Int32,
) -> Int32 {
  @io.check_range(src.length(), offset, len, "write")
  if len == 0 {
    return 0
  }
  @binary.BinaryWriterImpl::raw_write_impl(w, src, offset~, len~) catch {
    e => raise runtime_error("write", e)
  }
}

///|
pub impl AsyncRead for @fs.File with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  runtime_read(self, dst, offset, max_len)
}

///|
pub impl AsyncWrite for @fs.File with fn write(self, src, offset~, len~) {
  runtime_write(self, src, offset, len)
}

///|
/// Preserve the file adapter's durability guarantee on a successful flush.
pub impl AsyncWrite for @fs.File with fn flush(self) {
  self.sync() catch {
    e => raise runtime_error("flush", e)
  }
}

///|
pub impl AsyncRead for @socket.Tcp with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  runtime_read(self, dst, offset, max_len)
}

///|
pub impl AsyncWrite for @socket.Tcp with fn write(self, src, offset~, len~) {
  runtime_write(self, src, offset, len)
}

///|
pub impl AsyncWrite for @socket.Tcp with fn flush(_) {
  ()
}

///|
/// Core waits for writability before a Unix send and resolves outstanding
/// Windows overlapped operations before returning from cancellation.
pub impl AsyncWrite for @socket.Tcp with fn is_write_cancel_safe(_) {
  true
}

///|
#borrow(fd)
extern "c" fn shutdown_write(fd : @types.Fd) -> Int32 = "bu_end_output"

///|
pub impl AsyncWrite for @socket.Tcp with fn shutdown(self) {
  let code = shutdown_write(self.fd())
  if code != 0 {
    raise @platform.error("shutdown", code)
  }
}
