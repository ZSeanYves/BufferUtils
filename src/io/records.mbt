///|
/// Borrow the current input without advancing. A view is valid only until
/// the next operation on the same reader.
pub(open) trait BufRead: Read {
  fn fill_buf(Self) -> ArrayView[Byte] raise IoError
  fn consume(Self, Int32) -> Unit raise IoError
  fn has_data_left(Self) -> Bool raise IoError = _
  fn read_until(Self, Byte, Array[Byte]) -> Int32 raise IoError = _
  fn skip_until(Self, Byte) -> Int32 raise IoError = _
  fn read_line(Self, StringBuilder) -> Int32 raise IoError = _
}

///|
impl BufRead with fn has_data_left(self) {
  !self.fill_buf().is_empty()
}

///|
fn[R : BufRead] scan(
  r : R,
  delimiter : Byte,
  dst : Array[Byte]?,
) -> Int32 raise IoError {
  let mut done = 0
  for ;; {
    let view = r.fill_buf() catch {
      e => {
        e.retry_or_raise(done.to_int64())
        continue
      }
    }
    if view.is_empty() {
      return done
    }
    let n = @window.through(view, delimiter)
    let stop = view[n - 1] == delimiter
    if n > 0x7fffffff - done {
      raise io_error(InvalidData, "read_until", progress=done.to_int64())
    }
    if dst is Some(out) {
      if n > 0x7fffffff - out.length() {
        raise io_error(OutOfMemory, "read_until", progress=done.to_int64())
      }
      view[:n].blit_to(out, dst_offset=out.length())
    }
    r.consume(n) catch {
      e => {
        if dst is Some(out) {
          out.truncate(out.length() - n)
        }
        raise e.with_progress(done.to_int64())
      }
    }
    done += n
    if stop {
      return done
    }
  }
}

///|
impl BufRead with fn read_until(self, delimiter, out) {
  scan(self, delimiter, Some(out))
}

///|
/// Discard through a delimiter without retaining the skipped record.
impl BufRead with fn skip_until(self, delimiter) {
  scan(self, delimiter, None)
}

///|
impl BufRead with fn read_line(self, out) {
  let bytes = []
  let n = self.read_until(b'\n', bytes)
  let line = @utf8.decode(Bytes::from_array(bytes)) catch {
    _ => raise io_error(InvalidData, "read_line", progress=n.to_int64())
  }
  out.write_string(line)
  n
}

///|
/// Remove LF or CRLF only when the terminator was present.
pub fn decode_line(raw : BytesView) -> String raise IoError {
  let content = if raw.strip_suffix(b"\n") is Some(line) {
    line.strip_suffix(b"\r").unwrap_or(line)
  } else {
    raw
  }
  @utf8.decode(content) catch {
    _ => raise io_error(InvalidData, "lines", progress=raw.length().to_int64())
  }
}

///|
/// A lazy UTF-8 line cursor. Invalid UTF-8 consumes just the bad line.
///
/// ```mbt check
/// test {
///   let input = @io.MemoryReader::new(b"one\r\ntwo", max_chunk=1)
///   let lines = @io.BufReader::new(input).lines()
///   assert_eq(lines.next(), Some("one"))
///   assert_eq(lines.next(), Some("two"))
///   assert_eq(lines.next(), None)
/// }
/// ```
struct Lines[R] {
  reader : BufReader[R]
}

///|
pub fn[R] BufReader::lines(self : BufReader[R]) -> Lines[R] {
  { reader: self, }
}

///|
pub fn[R] Lines::into_inner(self : Lines[R]) -> BufReader[R] {
  self.reader
}

///|
pub fn[R : Read] Lines::next(self : Lines[R]) -> String? raise IoError {
  let bytes = []
  if BufRead::read_until(self.reader, b'\n', bytes) == 0 {
    return None
  }
  Some(decode_line(Bytes::from_array(bytes)))
}

///|
struct Split[R] {
  reader : BufReader[R]
  delimiter : Byte
}

///|
pub fn[R] BufReader::split(self : BufReader[R], delimiter : Byte) -> Split[R] {
  { reader: self, delimiter, }
}

///|
pub fn[R] Split::into_inner(self : Split[R]) -> BufReader[R] {
  self.reader
}

///|
pub fn[R : Read] Split::next(self : Split[R]) -> Bytes? raise IoError {
  let bytes = []
  let n = BufRead::read_until(self.reader, self.delimiter, bytes)
  if n == 0 {
    return None
  }
  if bytes[n - 1] == self.delimiter {
    bytes.truncate(n - 1)
  }
  Some(Bytes::from_array(bytes))
}
