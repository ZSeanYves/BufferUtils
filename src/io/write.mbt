///|
/// A write borrows its source until it returns and accepts a prefix. Only
/// `write_shared` permits retaining the input without copying it.
pub(open) trait Write {
  fn write(Self, Bytes, Int32, Int32) -> Int32 raise IoError
  fn flush(Self) -> Unit raise IoError
  fn write_array(Self, ArrayView[Byte]) -> Int32 raise IoError = _
  fn write_all(Self, ArrayView[Byte]) -> Unit raise IoError = _
  fn write_shared(Self, @buffer.SharedBytes) -> Int32 raise IoError = _
  fn write_vectored(Self, ArrayView[IoSlice]) -> Int32 raise IoError = _
  fn is_write_vectored(Self) -> Bool = _
}

///|
impl Write with fn write_array(self, src) {
  if src.is_empty() {
    return 0
  }
  checked_count(
    self.write(Bytes::from_array(src), 0, src.length()),
    src.length(),
    "write_array",
  )
}

///|
impl Write with fn write_all(self, src) {
  write_all_bytes(self, Bytes::from_array(src))
}

///|
impl Write with fn write_shared(self, bytes) {
  let v = bytes.as_bytes_view()
  checked_count(
    self.write(v.data(), v.start_offset(), v.length()),
    v.length(),
    "write_shared",
  )
}

///|
impl Write with fn write_vectored(self, segments) {
  for part in segments {
    if !part.is_empty() {
      let n = self.write(part.data(), part.offset(), part.len())
      return checked_count(n, part.len(), "write_vectored")
    }
  }
  0
}

///|
impl Write with fn is_write_vectored(_) {
  false
}

///|
pub fn[W : Write] write_all_bytes(
  w : W,
  data : Bytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Unit raise IoError {
  let size = len.unwrap_or(data.length() - offset)
  check_range(data.length(), offset, size, "write_all_bytes")
  complete("write_all_bytes", size, WriteZero, (pos, left) => {
    w.write(data, offset + pos, left)
  })
}

///|
pub fn[W : Write] write_shared(
  w : W,
  bytes : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Int32 raise IoError {
  let size = len.unwrap_or(bytes.len() - offset)
  check_range(bytes.len(), offset, size, "write_shared")
  if size == 0 {
    return 0
  }
  let part = try! bytes.slice(offset, offset + size)
  checked_count(w.write_shared(part), size, "write_shared")
}

///|
pub fn[W : Write] write_all_shared(
  w : W,
  bytes : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len? : Int32,
) -> Unit raise IoError {
  let size = len.unwrap_or(bytes.len() - offset)
  check_range(bytes.len(), offset, size, "write_all_shared")
  complete("write_all_shared", size, WriteZero, (pos, _) => {
    w.write_shared(try! bytes.slice(offset + pos, offset + size))
  })
}
