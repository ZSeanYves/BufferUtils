///|
/// Cancellation bypasses error handlers. Preserve structured I/O errors and
/// map runtime OS failures to the same categories as synchronous I/O.
fn map_async_error(operation : String, err : Error) -> Error {
  match err {
    @syncio.IoError::Io(_) => err
    @runtime_io.ReaderError::TransportError(cause, ..)
    | @runtime_io.WriterError::TransportError(cause, ..) =>
      map_async_error(operation, cause)
    @runtime_io.ReaderError::UnexpectedEof =>
      @syncio.io_error(@syncio.UnexpectedEof, operation)
    @runtime_io.ReaderError::LengthLimitExceeded =>
      @syncio.io_error(@syncio.Unsupported, operation)
    @os_error.OsError::OsError(category, raw_code~, context~) as os_error => {
      let kind = match category {
        NotFound | NotDirectory => @syncio.NotFound
        AccessDenied => @syncio.PermissionDenied
        ConnectionRefused => @syncio.ConnectionRefused
        OperationNotSupported => @syncio.Unsupported
        _ =>
          match retry_kind_ffi(raw_code) {
            1 => @syncio.Interrupted
            2 => @syncio.WouldBlock
            _ => @syncio.Backend
          }
      }
      @syncio.io_error(
        kind,
        operation,
        context~,
        raw_code~,
        message=os_error.to_string(),
      )
    }
    _ => @syncio.io_error(@syncio.Backend, operation, message=err.to_string())
  }
}
