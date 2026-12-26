///|
/// A read-ahead buffer. Only `consume` and reads advance the logical position.
/// The borrowed view returned by `buffer` lasts until the next reader operation.
struct BufReader[R] {
  source : R
  buf : @window.Window
}

///|
pub fn[R] BufReader::new(
  source : R,
  capacity~ : Int32 = DEFAULT_CAPACITY,
) -> BufReader[R] raise IoError {
  guard capacity > 0 else { raise io_error(InvalidInput, "BufReader") }
  { source, buf: @window.Window::new(capacity), }
}

///|
pub fn[R] BufReader::capacity(self : BufReader[R]) -> Int32 {
  self.buf.data.length()
}

///|
pub fn[R] BufReader::buffered_len(self : BufReader[R]) -> Int32 {
  self.buf.len()
}

///|
pub fn[R] BufReader::buffer(self : BufReader[R]) -> ArrayView[Byte] {
  self.buf.view()
}

///|
#alias(get_mut)
#alias(into_inner)
pub fn[R] BufReader::get_ref(self : BufReader[R]) -> R {
  self.source
}

///|
/// Detach unread bytes without a payload copy. The buffer can be reused.
pub fn[R] BufReader::into_shared_parts(
  self : BufReader[R],
) -> (R, @buffer.SharedBytes) raise @buffer.BufferError {
  (self.source, self.buf.take())
}

///|
pub fn[R] BufReader::into_parts(self : BufReader[R]) -> (R, Bytes) {
  let bytes = Bytes::from_array(self.buffer())
  self.buf.reset()
  (self.source, bytes)
}

///|
pub impl[R : Read] Read for BufReader[R] with fn read(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "BufReader.read")
  if len == 0 {
    return 0
  }
  if self.buffered_len() == 0 {
    if len >= self.capacity() {
      return checked_count(
        self.source.read(dst, offset, len),
        len,
        "BufReader.read",
      )
    }
    ignore(BufRead::fill_buf(self))
  }
  self.buf.read(dst, offset, len)
}

///|
pub impl[R : Read] BufRead for BufReader[R] with fn fill_buf(self) {
  if self.buffered_len() == 0 {
    let n = self.source.read(self.buf.data, 0, self.capacity())
    self.buf.commit(checked_count(n, self.capacity(), "fill_buf"))
  }
  self.buffer()
}

///|
pub impl[R : Read] BufRead for BufReader[R] with fn consume(self, n) {
  check_range(self.buffered_len(), 0, n, "consume")
  self.buf.consume(n)
}

///|
/// Fill across short reads until n bytes or EOF, without consuming them.
/// n must fit the configured capacity. A zero-length peek performs no I/O.
pub fn[R : Read] BufReader::peek(
  self : BufReader[R],
  n : Int32,
) -> ArrayView[Byte] raise IoError {
  check_range(self.capacity(), 0, n, "peek")
  if n > self.buf.len() {
    self.buf.compact()
    while self.buf.len() < n {
      let count = read_some(
        self.source,
        self.buf.data,
        self.buf.end,
        self.buf.spare(),
        0L,
      )
      if count == 0 {
        break
      }
      self.buf.commit(count)
    }
  }
  self.buffer()[:n]
}

///|
pub impl[R : Seek] Seek for BufReader[R] with fn seek(self, from) {
  let pos = self.source.seek(from.adjust_for_buffer(self.buffered_len()))
  self.buf.reset()
  pos
}

///|
pub impl[R : Seek] Seek for BufReader[R] with fn stream_position(self) {
  let pos = self.source.stream_position()
  let unread = self.buffered_len().to_int64()
  guard pos >= unread else {
    raise io_error(ContractViolation, "stream_position")
  }
  pos - unread
}

///|
/// Reuse any prefix still in the read-ahead buffer.
pub fn[R : Seek] BufReader::seek_relative(
  self : BufReader[R],
  offset : Int64,
) -> Unit raise IoError {
  if offset >= -self.buf.start.to_int64() &&
    offset <= self.buffered_len().to_int64() {
    self.buf.consume(offset.to_int())
  } else {
    ignore(Seek::seek(self, Current(offset)))
  }
}
