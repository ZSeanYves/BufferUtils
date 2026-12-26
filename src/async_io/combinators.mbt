///|
/// Lazy UTF-8 lines over an asynchronous buffered reader.
pub struct AsyncLines[R] {
  reader : AsyncBufReader[R]
}

///|
pub fn[R] AsyncBufReader::lines(self : AsyncBufReader[R]) -> AsyncLines[R] {
  { reader: self, }
}

///|
pub fn[R] AsyncLines::into_inner(self : AsyncLines[R]) -> AsyncBufReader[R] {
  self.reader
}

///|
pub async fn[R : AsyncRead] AsyncLines::next(self : AsyncLines[R]) -> String? {
  let raw = AsyncBufRead::read_until(self.reader, b'\n')
  if raw.is_empty() {
    return None
  }
  let mut end = raw.length()
  if raw[end - 1] == b'\n' {
    end -= 1
    if end > 0 && raw[end - 1] == b'\r' {
      end -= 1
    }
  }
  Some(
    @utf8.decode(raw[0:end]) catch {
      _ => raise @syncio.io_error(@syncio.InvalidData, "AsyncLines::next")
    },
  )
}

///|
/// Lazy delimiter-separated bytes over an asynchronous buffered reader.
pub struct AsyncSplit[R] {
  reader : AsyncBufReader[R]
  delimiter : Byte
}

///|
pub fn[R] AsyncBufReader::split(
  self : AsyncBufReader[R],
  delimiter : Byte,
) -> AsyncSplit[R] {
  { reader: self, delimiter, }
}

///|
pub fn[R] AsyncSplit::into_inner(self : AsyncSplit[R]) -> AsyncBufReader[R] {
  self.reader
}

///|
pub async fn[R : AsyncRead] AsyncSplit::next(self : AsyncSplit[R]) -> Bytes? {
  let raw = AsyncBufRead::read_until(self.reader, self.delimiter)
  if raw.is_empty() {
    return None
  }
  if raw[raw.length() - 1] == self.delimiter {
    Some(raw[0:raw.length() - 1].to_owned())
  } else {
    Some(raw)
  }
}

///|
/// Read one asynchronous source to EOF and then continue with another.
pub struct AsyncChain[A, B] {
  first : A
  second : B
  mut first_done : Bool
}

///|
pub fn[A, B] AsyncChain::new(first : A, second : B) -> AsyncChain[A, B] {
  { first, second, first_done: false, }
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if offset < 0 || max_len < 0 || offset > destination.length() - max_len {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncChain::read")
  }
  if max_len == 0 {
    return 0
  }
  if !self.first_done {
    let count = read_checked(self.first, destination, offset, max_len)
    if count != 0 {
      return count
    }
    self.first_done = true
  }
  read_checked(self.second, destination, offset, max_len)
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn poll_read_shared(
  self,
  max_len~,
) {
  if max_len < 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncChain::read")
  }
  if max_len == 0 {
    return Some(empty_chunk)
  }
  if !self.first_done {
    match AsyncRead::poll_read_shared(self.first, max_len~) {
      Some(chunk) if chunk.is_empty() => self.first_done = true
      result => return result
    }
  }
  AsyncRead::poll_read_shared(self.second, max_len~)
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn try_read_shared(
  self,
  max_len~,
) {
  if max_len < 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncChain::read")
  }
  if max_len == 0 {
    return Some(empty_chunk)
  }
  if !self.first_done {
    match AsyncRead::try_read_shared(self.first, max_len~) {
      Some(chunk) if chunk.is_empty() => self.first_done = true
      result => return result
    }
  }
  AsyncRead::try_read_shared(self.second, max_len~)
}

///|
/// Limit an asynchronous reader to a fixed byte count.
pub struct AsyncTake[R] {
  inner : R
  mut remaining : Int64
}

///|
pub fn[R] AsyncTake::new(
  inner : R,
  limit : Int64,
) -> AsyncTake[R] raise @syncio.IoError {
  if limit < 0L {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncTake::new")
  }
  { inner, remaining: limit, }
}

///|
pub fn[R] AsyncTake::remaining(self : AsyncTake[R]) -> Int64 {
  self.remaining
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if offset < 0 || max_len < 0 || offset > destination.length() - max_len {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncTake::read")
  }
  if self.remaining == 0L || max_len == 0 {
    return 0
  }
  let limited = Int64::min(self.remaining, max_len.to_int64()).to_int()
  let count = read_checked(self.inner, destination, offset, limited)
  self.remaining -= count.to_int64()
  count
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn poll_read_shared(
  self,
  max_len~,
) {
  let limited = self.shared_limit(max_len)
  if limited == 0 {
    return Some(empty_chunk)
  }
  self.accept_shared(
    AsyncRead::poll_read_shared(self.inner, max_len=limited),
    limited,
  )
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn try_read_shared(
  self,
  max_len~,
) {
  let limited = self.shared_limit(max_len)
  if limited == 0 {
    return Some(empty_chunk)
  }
  self.accept_shared(
    AsyncRead::try_read_shared(self.inner, max_len=limited),
    limited,
  )
}

///|
fn[R] AsyncTake::shared_limit(
  self : AsyncTake[R],
  max_len : Int32,
) -> Int32 raise @syncio.IoError {
  if max_len < 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncTake::read")
  }
  Int64::min(self.remaining, max_len.to_int64()).to_int()
}

///|
fn[R] AsyncTake::accept_shared(
  self : AsyncTake[R],
  result : @buffer.SharedBytes?,
  limited : Int32,
) -> @buffer.SharedBytes? raise @syncio.IoError {
  if result is Some(chunk) {
    if chunk.len() > limited {
      raise @syncio.io_error(@syncio.ContractViolation, "async shared read")
    }
    self.remaining -= chunk.len().to_int64()
  }
  result
}

///|
/// A stream composed of independently buffered asynchronous read/write halves.
pub struct AsyncBufStream[R, W] {
  reader : AsyncBufReader[R]
  writer : AsyncBufWriter[W]
}

///|
pub fn[R, W] AsyncBufStream::new(
  reader : R,
  writer : W,
  capacity~ : Int32 = 8192,
) -> AsyncBufStream[R, W] raise @syncio.IoError {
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
pub impl[R : AsyncRead, W] AsyncRead for AsyncBufStream[R, W] with fn poll_read(
  self,
  destination,
  offset~,
  max_len~,
) {
  AsyncRead::poll_read(self.reader, destination, offset~, max_len~)
}

///|
pub impl[R : AsyncRead, W] AsyncRead for AsyncBufStream[R, W] with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  AsyncRead::read(self.reader, destination, offset~, max_len~)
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
  amount,
) {
  AsyncBufRead::consume(self.reader, amount)
}

///|
pub impl[R : AsyncRead, W] AsyncBufRead for AsyncBufStream[R, W] with fn read_until(
  self,
  delimiter,
) {
  AsyncBufRead::read_until(self.reader, delimiter)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn poll_write(
  self,
  source,
  offset~,
  len~,
) {
  AsyncWrite::poll_write(self.writer, source, offset~, len~)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn poll_write_shared(
  self,
  source,
) {
  AsyncWrite::poll_write_shared(self.writer, source)
}

///|
pub impl[R, W : AsyncWrite] AsyncWrite for AsyncBufStream[R, W] with fn write(
  self,
  source,
  offset~,
  len~,
) {
  AsyncWrite::write(self.writer, source, offset~, len~)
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
