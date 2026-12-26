///|
/// Separate buffering per direction. A read does not flush pending output.
struct AsyncBufStream[R, W] {
  reader : AsyncBufReader[R]
  writer : AsyncBufWriter[W]
}

///|
pub fn[R, W] AsyncBufStream::new(
  reader : R,
  writer : W,
  capacity~ : Int32 = @io.DEFAULT_CAPACITY,
) -> AsyncBufStream[R, W] raise @io.IoError {
  {
    reader: AsyncBufReader::new(reader, capacity~),
    writer: AsyncBufWriter::new(writer, capacity~),
  }
}

///|
pub fn[R, W] AsyncBufStream::into_parts(
  self : AsyncBufStream[R, W],
) -> (AsyncBufReader[R], AsyncBufWriter[W]) {
  (self.reader, self.writer)
}

///|
pub impl[R : AsyncRead, W] AsyncRead for AsyncBufStream[R, W] with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  AsyncRead::read(self.reader, dst, offset~, max_len~)
}

///|
pub impl[R : AsyncRead, W] AsyncRead for AsyncBufStream[R, W] with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  AsyncRead::poll_read(self.reader, dst, offset~, max_len~)
}

///|
pub impl[R : AsyncRead, W] AsyncBufRead for AsyncBufStream[R, W] with fn fill_buf(
  self,
) {
  AsyncBufRead::fill_buf(self.reader)
}

///|
pub impl[R : AsyncRead, W] AsyncBufRead for AsyncBufStream[R, W] with fn consume(
  self,
  n,
) {
  AsyncBufRead::consume(self.reader, n)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn write(
  self,
  src,
  offset~,
  len~,
) {
  AsyncWrite::write(self.writer, src, offset~, len~)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn write_shared(
  self,
  src,
) {
  AsyncWrite::write_shared(self.writer, src)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  AsyncWrite::poll_write(self.writer, src, offset~, len~)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn poll_write_shared(
  self,
  src,
) {
  AsyncWrite::poll_write_shared(self.writer, src)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn is_write_cancel_safe(
  self,
) {
  AsyncWrite::is_write_cancel_safe(self.writer)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn flush(
  self,
) {
  AsyncWrite::flush(self.writer)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn shutdown(
  self,
) {
  AsyncWrite::shutdown(self.writer)
}
