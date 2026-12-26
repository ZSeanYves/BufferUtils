///|
/// Coalesce small writes. A failed flush keeps only the unwritten suffix.
/// Flush explicitly before dropping or closing the underlying writer.
struct BufWriter[W] {
  sink : W
  buf : @window.Window
}

///|
pub fn[W] BufWriter::new(
  sink : W,
  capacity~ : Int32 = DEFAULT_CAPACITY,
) -> BufWriter[W] raise IoError {
  guard capacity > 0 else { raise io_error(InvalidInput, "BufWriter") }
  { sink, buf: @window.Window::new(capacity), }
}

///|
pub fn[W] BufWriter::buffered_len(self : BufWriter[W]) -> Int32 {
  self.buf.len()
}

///|
pub fn[W] BufWriter::capacity(self : BufWriter[W]) -> Int32 {
  self.buf.data.length()
}

///|
pub fn[W] BufWriter::buffer(self : BufWriter[W]) -> ArrayView[Byte] {
  self.buf.view()
}

///|
#alias(get_mut)
pub fn[W] BufWriter::get_ref(self : BufWriter[W]) -> W {
  self.sink
}

///|
pub fn[W] BufWriter::into_parts(
  self : BufWriter[W],
) -> (W, @buffer.SharedBytes) raise @buffer.BufferError {
  (self.sink, self.buf.take())
}

///|
fn[W : Write] BufWriter::drain(self : BufWriter[W]) -> Unit raise IoError {
  let buf = self.buf
  if buf.len() == 0 {
    return
  }
  let count = buf.len()
  write_all_bytes(
    self.sink,
    buf.data.unsafe_reinterpret_as_bytes(),
    offset=buf.start,
    len=count,
  ) catch {
    Io(_) as e => {
      buf.consume(e.progress().to_int())
      raise e
    }
  }
  buf.reset()
}

///|
pub impl[W : Write] Write for BufWriter[W] with fn write(self, src, offset, len) {
  check_range(src.length(), offset, len, "BufWriter.write")
  if len == 0 {
    return 0
  }
  if len > self.buf.spare() {
    self.drain() catch {
      e => raise e.with_progress(0)
    }
  }
  if len >= self.capacity() {
    return checked_count(
      self.sink.write(src, offset, len),
      len,
      "BufWriter.write",
    )
  }
  self.buf.append(src, offset, len)
  len
}

///|
pub impl[W : Write] Write for BufWriter[W] with fn flush(self) {
  let n = self.buffered_len()
  self.drain()
  self.sink.flush() catch {
    e => raise e.with_progress(n.to_int64())
  }
}

///|
struct BufWriterFinishError[W] {
  writer : BufWriter[W]
  cause : IoError
}

///|
pub fn[W] BufWriterFinishError::error(
  self : BufWriterFinishError[W],
) -> IoError {
  self.cause
}

///|
pub fn[W] BufWriterFinishError::into_inner(
  self : BufWriterFinishError[W],
) -> BufWriter[W] {
  self.writer
}

///|
pub fn[W : Write] BufWriter::finish(
  self : BufWriter[W],
) -> Result[W, BufWriterFinishError[W]] {
  Write::flush(self) catch {
    cause => return Err({ writer: self, cause, })
  }
  Ok(self.sink)
}

///|
pub impl[W : Write + Seek] Seek for BufWriter[W] with fn seek(self, from) {
  Write::flush(self)
  Seek::seek(self.sink, from)
}

///|
pub impl[W : Write + Seek] Seek for BufWriter[W] with fn stream_position(self) {
  Write::flush(self)
  Seek::stream_position(self.sink)
}

///|
pub(open) trait Sink {
  fn send(Self, Bytes, Int32, Int32) -> Unit raise IoError
  fn close(Self) -> Unit raise IoError
}

///|
pub impl[W : Write] Sink for BufWriter[W] with fn send(self, src, offset, len) {
  write_all_bytes(self, src, offset~, len~)
}

///|
pub impl[W : Write] Sink for BufWriter[W] with fn close(self) {
  Write::flush(self)
}
