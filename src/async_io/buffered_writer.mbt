///|
/// A recoverable, bounded writer. Commit each short write to the window
/// before the next cancellation point, so retrying flush never replays it.
struct AsyncBufWriter[W] {
  sink : W
  buf : @window.Window
}

///|
pub fn[W] AsyncBufWriter::new(
  sink : W,
  capacity~ : Int32 = @io.DEFAULT_CAPACITY,
) -> AsyncBufWriter[W] raise @io.IoError {
  guard capacity > 0 else { raise @io.io_error(InvalidInput, "AsyncBufWriter") }
  { sink, buf: @window.Window::new(capacity), }
}

///|
pub fn[W] AsyncBufWriter::capacity(self : AsyncBufWriter[W]) -> Int32 {
  self.buf.data.length()
}

///|
pub fn[W] AsyncBufWriter::buffered_len(self : AsyncBufWriter[W]) -> Int32 {
  self.buf.len()
}

///|
#alias(get_mut)
pub fn[W] AsyncBufWriter::get_ref(self : AsyncBufWriter[W]) -> W {
  self.sink
}

///|
pub fn[W] AsyncBufWriter::into_parts(
  self : AsyncBufWriter[W],
) -> (W, @buffer.SharedBytes) raise @buffer.BufferError {
  (self.sink, self.buf.take())
}

///|
pub async fn[W : AsyncWrite] AsyncBufWriter::finish(
  self : AsyncBufWriter[W],
) -> W {
  AsyncWrite::flush(self)
  self.sink
}

///|
async fn[W : AsyncWrite] AsyncBufWriter::drain(
  self : AsyncBufWriter[W],
) -> Unit {
  let buf = self.buf
  let initial = buf.len()
  let mut writes = 0
  while buf.len() != 0 {
    let part = Borrowed(
      buf.data.unsafe_reinterpret_as_bytes()[buf.start:buf.end],
    )
    let n = write_some(self.sink, part, initial - buf.len())
    buf.consume(n)
    writes += 1
    if should_yield(writes) {
      @async.pause()
      writes = 0
    }
  }
}

///|
fn[W : AsyncWrite] AsyncBufWriter::poll(
  self : AsyncBufWriter[W],
  part : Chunk,
) -> Int32? raise {
  if part.len() == 0 {
    return Some(0)
  }
  if self.buffered_len() == 0 && part.len() >= self.capacity() {
    guard part.poll(self.sink) is Some(n) else { return None }
    return Some(@io.checked_count(n, part.len(), "poll_write"))
  }
  let n = part.len().min(self.buf.spare())
  if n == 0 {
    return None
  }
  match part {
    Borrowed(v) | Shared(v) => self.buf.append(v.data(), v.start_offset(), n)
  }
  Some(n)
}

///|
async fn[W : AsyncWrite] AsyncBufWriter::accept(
  self : AsyncBufWriter[W],
  part : Chunk,
) -> Int32 {
  if part.len() == 0 {
    return 0
  }
  if self.buf.spare() == 0 {
    self.drain() catch {
      @io.IoError::Io(_) as e => raise e.with_progress(0)
      e => raise e
    }
  }
  if self.buffered_len() == 0 && part.len() >= self.capacity() {
    return @io.checked_count(part.send(self.sink), part.len(), "write")
  }
  guard! self.poll(part) is Some(n)
  n
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn is_write_cancel_safe(
  self,
) {
  self.sink.is_write_cancel_safe()
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  @io.check_range(src.length(), offset, len, "poll_write")
  self.poll(Borrowed(src[offset:offset + len]))
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn poll_write_shared(
  self,
  src,
) {
  self.poll(Shared(src.as_bytes_view()))
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn write(
  self,
  src,
  offset~,
  len~,
) {
  @io.check_range(src.length(), offset, len, "write")
  self.accept(Borrowed(src[offset:offset + len]))
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn write_shared(
  self,
  src,
) {
  self.accept(Shared(src.as_bytes_view()))
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn flush(self) {
  let n = self.buffered_len()
  self.drain()
  self.sink.flush() catch {
    @io.IoError::Io(_) as e => raise e.with_progress(n.to_int64())
    e => raise e
  }
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn shutdown(self) {
  self.drain()
  self.sink.shutdown()
}

///|
pub impl[W : AsyncWrite + AsyncSeek] AsyncSeek for AsyncBufWriter[W] with fn seek(
  self,
  from,
) {
  AsyncWrite::flush(self)
  AsyncSeek::seek(self.sink, from)
}

///|
pub impl[W : AsyncWrite + AsyncSeek] AsyncSeek for AsyncBufWriter[W] with fn stream_position(
  self,
) {
  AsyncWrite::flush(self)
  AsyncSeek::stream_position(self.sink)
}
