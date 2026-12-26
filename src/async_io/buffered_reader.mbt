///|
/// Buffered input. Serialize operations on each half. Views returned by
/// fill_buf are borrowed until the next operation on this reader.
struct AsyncBufReader[R] {
  source : R
  buf : @window.Window
}

///|
pub fn[R] AsyncBufReader::new(
  source : R,
  capacity~ : Int32 = @io.DEFAULT_CAPACITY,
) -> AsyncBufReader[R] raise @io.IoError {
  guard capacity > 0 else { raise @io.io_error(InvalidInput, "AsyncBufReader") }
  { source, buf: @window.Window::new(capacity), }
}

///|
pub fn[R] AsyncBufReader::capacity(self : AsyncBufReader[R]) -> Int32 {
  self.buf.data.length()
}

///|
pub fn[R] AsyncBufReader::buffered_len(self : AsyncBufReader[R]) -> Int32 {
  self.buf.len()
}

///|
#alias(get_mut)
#alias(into_inner)
pub fn[R] AsyncBufReader::get_ref(self : AsyncBufReader[R]) -> R {
  self.source
}

///|
pub fn[R] AsyncBufReader::into_parts(self : AsyncBufReader[R]) -> (R, Bytes) {
  let bytes = Bytes::from_array(self.buf.view())
  self.buf.reset()
  (self.source, bytes)
}

///|
pub fn[R] AsyncBufReader::into_shared_parts(
  self : AsyncBufReader[R],
) -> (R, @buffer.SharedBytes) raise @buffer.BufferError {
  (self.source, self.buf.take())
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncBufReader[R] with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  @io.check_range(dst.length(), offset, max_len, "poll_read")
  if max_len == 0 {
    return Some(0)
  }
  if self.buffered_len() == 0 {
    if max_len >= self.capacity() {
      guard self.source.poll_read(dst, offset~, max_len~) is Some(n) else {
        return None
      }
      return Some(@io.checked_count(n, max_len, "poll_read"))
    }
    guard self.source.poll_read(
        self.buf.data,
        offset=0,
        max_len=self.capacity(),
      )
      is Some(n) else {
      return None
    }
    self.buf.commit(@io.checked_count(n, self.capacity(), "poll_read"))
  }
  Some(self.buf.read(dst, offset, max_len))
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncBufReader[R] with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, max_len, "read")
  if max_len == 0 {
    return 0
  }
  if self.buffered_len() == 0 {
    if max_len >= self.capacity() {
      return @io.checked_count(
        self.source.read(dst, offset~, max_len~),
        max_len,
        "read",
      )
    }
    ignore(AsyncBufRead::fill_buf(self))
  }
  self.buf.read(dst, offset, max_len)
}

///|
pub impl[R : AsyncRead] AsyncBufRead for AsyncBufReader[R] with fn fill_buf(
  self,
) {
  if self.buffered_len() == 0 {
    let n = self.source.read(self.buf.data, offset=0, max_len=self.capacity())
    self.buf.commit(@io.checked_count(n, self.capacity(), "fill_buf"))
  }
  self.buf.view()
}

///|
pub impl[R : AsyncRead] AsyncBufRead for AsyncBufReader[R] with fn consume(
  self,
  n,
) {
  @io.check_range(self.buffered_len(), 0, n, "consume")
  self.buf.consume(n)
}

///|
pub impl[R : AsyncSeek] AsyncSeek for AsyncBufReader[R] with fn seek(self, from) {
  let pos = self.source.seek(from.adjust_for_buffer(self.buffered_len()))
  self.buf.reset()
  pos
}

///|
pub impl[R : AsyncSeek] AsyncSeek for AsyncBufReader[R] with fn stream_position(
  self,
) {
  let pos = self.source.stream_position()
  let unread = self.buffered_len().to_int64()
  guard pos >= unread else {
    raise @io.io_error(ContractViolation, "stream_position")
  }
  pos - unread
}
