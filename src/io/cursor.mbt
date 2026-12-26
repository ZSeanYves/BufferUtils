///|
/// Read, overwrite and seek within owned memory. Seeking beyond the end
/// does not allocate. A later nonempty write zero-fills the gap.
struct Cursor {
  bytes : Array[Byte]
  mut pos : Int32
}

///|
pub fn Cursor::new(bytes : ArrayView[Byte]) -> Cursor {
  { bytes: bytes.to_owned(), pos: 0, }
}

///|
pub fn Cursor::position(self : Cursor) -> Int64 {
  self.pos.to_int64()
}

///|
pub fn Cursor::len(self : Cursor) -> Int32 {
  self.bytes.length()
}

///|
pub fn Cursor::to_bytes(self : Cursor) -> Bytes {
  Bytes::from_array(self.bytes)
}

///|
pub impl Seek for Cursor with fn seek(self, from) {
  let target = from.resolve(current=self.position(), end=self.len().to_int64())
  guard target <= 0x7fffffffL else {
    raise io_error(InvalidInput, "Cursor.seek")
  }
  self.pos = target.to_int()
  target
}

///|
pub impl BufRead for Cursor with fn fill_buf(self) {
  self.bytes[self.pos:]
}

///|
pub impl BufRead for Cursor with fn consume(self, n) {
  check_range((self.len() - self.pos).max(0), 0, n, "consume")
  self.pos += n
}

///|
pub impl Read for Cursor with fn read(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "Cursor.read")
  let src = self.bytes[self.pos:][:len]
  dst.mut_view(start=offset).blit_from_array(src)
  self.pos += src.length()
  src.length()
}

///|
pub impl Write for Cursor with fn write(self, src, offset, len) {
  check_range(src.length(), offset, len, "Cursor.write")
  if len == 0 {
    return 0
  }
  check_range(0x7fffffff, self.pos, len, "Cursor.write")
  if self.pos > self.len() {
    self.bytes.resize(self.pos, b'\x00')
  }
  @buffer.SharedBytes::from_bytes(src[offset:offset + len])
  .view()
  .blit_to(self.bytes, dst_offset=self.pos)
  self.pos += len
  len
}

///|
pub impl Write for Cursor with fn flush(_) {
  ()
}
