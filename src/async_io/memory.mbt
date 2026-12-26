///|
/// A seekable asynchronous view over an immutable byte range.
struct AsyncMemoryReader {
  source : @io.MemoryReader
  mut closed : Bool
}

///|
pub fn AsyncMemoryReader::new(data : BytesView) -> AsyncMemoryReader {
  let bytes = @buffer.SharedBytes::from_bytes(data)
  { source: try! @io.MemoryReader::from_shared(bytes), closed: false, }
}

///|
fn AsyncMemoryReader::open(
  self : AsyncMemoryReader,
) -> @io.MemoryReader raise @io.IoError {
  if self.closed {
    raise @io.io_error(Closed, "memory reader")
  }
  self.source
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.Read::read(self.open(), dst, offset, max_len)
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  Some(@io.Read::read(self.open(), dst, offset, max_len))
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn try_read_shared(self, max_len~) {
  @io.Read::try_read_shared(self.open(), max_len)
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn poll_read_shared(
  self,
  max_len~,
) {
  @io.Read::try_read_shared(self.open(), max_len)
}

///|
pub impl AsyncSeek for AsyncMemoryReader with fn seek(self, from) {
  @io.Seek::seek(self.open(), from)
}

///|
pub impl AsyncClose for AsyncMemoryReader with fn close(self) {
  self.closed = true
}

///|
pub impl AsyncClose for AsyncMemoryReader with fn is_closed(self) {
  self.closed
}

///|
struct AsyncMemoryWriter {
  sink : @io.MemoryWriter
  mut closed : Bool
}

///|
pub fn AsyncMemoryWriter::new() -> AsyncMemoryWriter {
  { sink: try! @io.MemoryWriter::new(), closed: false, }
}

///|
pub fn AsyncMemoryWriter::to_shared_bytes(
  self : AsyncMemoryWriter,
) -> @buffer.SharedBytes {
  self.sink.to_shared_bytes()
}

///|
pub fn AsyncMemoryWriter::to_bytes(self : AsyncMemoryWriter) -> Bytes {
  self.sink.to_bytes()
}

///|
fn AsyncMemoryWriter::open(
  self : AsyncMemoryWriter,
) -> @io.MemoryWriter raise @io.IoError {
  if self.closed {
    raise @io.io_error(Closed, "memory writer")
  }
  self.sink
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  Some(@io.Write::write(self.open(), src, offset, len))
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn write(
  self,
  src,
  offset~,
  len~,
) {
  @io.Write::write(self.open(), src, offset, len)
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn poll_write_shared(self, src) {
  Some(@io.Write::write_shared(self.open(), src))
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn write_shared(self, src) {
  @io.Write::write_shared(self.open(), src)
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn flush(self) {
  ignore(self.open())
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn shutdown(self) {
  self.closed = true
}

///|
pub impl AsyncClose for AsyncMemoryWriter with fn close(self) {
  self.closed = true
}

///|
pub impl AsyncClose for AsyncMemoryWriter with fn is_closed(self) {
  self.closed
}
