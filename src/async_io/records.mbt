///|
pub(open) trait AsyncBufRead: AsyncRead {
  async fn fill_buf(Self) -> ArrayView[Byte]
  fn consume(Self, Int32) -> Unit raise @io.IoError
  async fn has_data_left(Self) -> Bool = _
  async fn read_until(Self, Byte) -> Bytes = _
}

///|
impl AsyncBufRead with fn has_data_left(self) {
  !self.fill_buf().is_empty()
}

///|
impl AsyncBufRead with fn read_until(self, delimiter) {
  record(self, delimiter, [])
}

///|
/// Lazy cursors keep the partial record across cancellation. No borrowed
/// read-ahead view survives a suspension.
async fn[R : AsyncBufRead] record(
  reader : R,
  delimiter : Byte,
  partial : Array[Byte],
) -> Bytes {
  let mut reads = 0
  for ;; {
    let view = reader.fill_buf() catch {
      @io.IoError::Io(_) as e => {
        retry(e, partial.length().to_int64())
        continue
      }
      e => raise e
    }
    if view.is_empty() {
      break
    }
    let n = @window.through(view, delimiter)
    let stop = view[n - 1] == delimiter
    if n > 0x7fffffff - partial.length() {
      raise @io.io_error(
        OutOfMemory,
        "read_until",
        progress=partial.length().to_int64(),
      )
    }
    view[:n].blit_to(partial, dst_offset=partial.length())
    reader.consume(n) catch {
      e => {
        partial.truncate(partial.length() - n)
        raise e.with_progress(partial.length().to_int64())
      }
    }
    if stop {
      break
    }
    reads += 1
    if should_yield(reads) {
      @async.pause()
      reads = 0
    }
  }
  let bytes = Bytes::from_array(partial)
  partial.clear()
  bytes
}

///|
struct AsyncLines[R] {
  reader : AsyncBufReader[R]
  partial : Array[Byte]
}

///|
pub fn[R] AsyncBufReader::lines(self : AsyncBufReader[R]) -> AsyncLines[R] {
  { reader: self, partial: [], }
}

///|
pub fn[R] AsyncLines::into_inner(self : AsyncLines[R]) -> AsyncBufReader[R] {
  self.reader
}

///|
pub async fn[R : AsyncRead] AsyncLines::next(self : AsyncLines[R]) -> String? {
  let line = record(self.reader, b'\n', self.partial)
  if line.is_empty() {
    None
  } else {
    Some(@io.decode_line(line))
  }
}

///|
struct AsyncSplit[R] {
  reader : AsyncBufReader[R]
  delimiter : Byte
  partial : Array[Byte]
}

///|
pub fn[R] AsyncBufReader::split(
  self : AsyncBufReader[R],
  delimiter : Byte,
) -> AsyncSplit[R] {
  { reader: self, delimiter, partial: [], }
}

///|
pub fn[R] AsyncSplit::into_inner(self : AsyncSplit[R]) -> AsyncBufReader[R] {
  self.reader
}

///|
pub async fn[R : AsyncRead] AsyncSplit::next(self : AsyncSplit[R]) -> Bytes? {
  let bytes = record(self.reader, self.delimiter, self.partial)
  if bytes.is_empty() {
    return None
  }
  let last = bytes.length() - 1
  Some(
    if bytes[last] == self.delimiter {
      bytes[:last].to_owned()
    } else {
      bytes
    },
  )
}
