///|
/// A cancellation-aware buffered reader over an `AsyncRead` implementation.
pub struct AsyncBufReader[R] {
  inner : R
  buffer : FixedArray[Byte]
  mut start : Int32
  mut end : Int32
}

///|
pub fn[R] AsyncBufReader::new(
  inner : R,
  capacity~ : Int32 = 8192,
) -> AsyncBufReader[R] raise @syncio.IoError {
  if capacity <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncBufReader::new")
  }
  {
    inner,
    buffer: FixedArray::make(capacity, (0).to_byte()),
    start: 0,
    end: 0,
  }
}

///|
/// Return the number of unread bytes held in the internal buffer.
pub fn[R] AsyncBufReader::buffered_len(self : AsyncBufReader[R]) -> Int32 {
  self.end - self.start
}

///|
pub fn[R] AsyncBufReader::get_ref(self : AsyncBufReader[R]) -> R {
  self.inner
}

///|
pub fn[R] AsyncBufReader::get_mut(self : AsyncBufReader[R]) -> R {
  self.inner
}

///|
pub fn[R] AsyncBufReader::into_parts(self : AsyncBufReader[R]) -> (R, Bytes) {
  (self.inner, Bytes::from_array(self.buffer[self.start:self.end]))
}

///|
async fn[R : AsyncRead] AsyncBufReader::refill(
  self : AsyncBufReader[R],
) -> Int32 {
  let count = read_checked(self.inner, self.buffer, 0, self.buffer.length())
  self.start = 0
  self.end = count
  count
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncBufReader[R] with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  check_range(destination.length(), offset, max_len, "async buffered read")
  if self.buffered_len() == 0 && max_len > 0 {
    if max_len >= self.buffer.length() {
      return read_checked(self.inner, destination, offset, max_len)
    }
    ignore(self.refill())
  }
  self.read_resident(destination, offset, max_len)
}

///|
fn[R] AsyncBufReader::read_resident(
  self : AsyncBufReader[R],
  destination : FixedArray[Byte],
  offset : Int32,
  max_len : Int32,
) -> Int32 {
  let count = Int32::min(max_len, self.buffered_len())
  FixedArray::unsafe_blit(destination, offset, self.buffer, self.start, count)
  self.start += count
  count
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncBufReader[R] with fn poll_read(
  self,
  destination,
  offset~,
  max_len~,
) {
  check_range(destination.length(), offset, max_len, "async buffered read")
  if self.buffered_len() == 0 && max_len > 0 {
    if max_len >= self.buffer.length() {
      return poll_read_checked(self.inner, destination, offset, max_len)
    }
    guard poll_read_checked(self.inner, self.buffer, 0, self.buffer.length())
      is Some(n) else {
      return None
    }
    self.start = 0
    self.end = n
  }
  Some(self.read_resident(destination, offset, max_len))
}

///|
pub impl[R : AsyncRead] AsyncBufRead for AsyncBufReader[R] with fn fill_buf(
  self,
) {
  if self.buffered_len() == 0 {
    ignore(self.refill())
  }
  self.buffer[self.start:self.end]
}

///|
pub impl[R : AsyncRead] AsyncBufRead for AsyncBufReader[R] with fn consume(
  self,
  amount,
) {
  if amount < 0 || amount > self.buffered_len() {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "async buffered consume",
      message="amount exceeds the filled buffer",
    )
  }
  self.start += amount
}

///|
pub impl[R : AsyncSeek] AsyncSeek for AsyncBufReader[R] with fn seek(self, from) {
  let adjusted = match from {
    Current(offset) => Current(offset - self.buffered_len().to_int64())
    other => other
  }
  let position = AsyncSeek::seek(self.inner, adjusted)
  self.start = 0
  self.end = 0
  position
}

///|
pub impl[R : AsyncSeek] AsyncSeek for AsyncBufReader[R] with fn stream_position(
  self,
) {
  AsyncSeek::stream_position(self.inner) - self.buffered_len().to_int64()
}

///|
pub fn[R] AsyncBufReader::into_inner(self : AsyncBufReader[R]) -> R {
  self.inner
}
