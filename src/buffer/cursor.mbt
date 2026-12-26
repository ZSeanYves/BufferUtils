///|
/// An independent position over immutable input. Failed scalar and text
/// reads leave the position unchanged.
struct BytesCursor {
  input : SharedBytes
  mut pos : Int32
}

///|
pub fn SharedBytes::cursor(self : SharedBytes) -> BytesCursor {
  { input: self, pos: 0, }
}

///|
pub fn BytesCursor::new(input : SharedBytes) -> BytesCursor {
  input.cursor()
}

///|
pub fn BytesCursor::position(self : BytesCursor) -> Int32 {
  self.pos
}

///|
pub impl Buf for BytesCursor with fn remaining(self) {
  self.input.len() - self.pos
}

///|
pub impl Buf for BytesCursor with fn chunk(self) {
  { bytes: self.input.bytes[self.pos:], }
}

///|
pub impl Buf for BytesCursor with fn advance(self, n) {
  require_bytes(n, self.remaining())
  self.pos += n
}

///|
#inline
pub impl Buf for BytesCursor with fn copy_to_bytes(self, count) {
  require_bytes(count, self.remaining())
  let start = self.pos
  self.pos += count
  { bytes: self.input.bytes[start:self.pos], }
}

///|
pub fn BytesCursor::is_empty(self : BytesCursor) -> Bool {
  self.remaining() == 0
}

///|
pub fn BytesCursor::copy_to_fixed(
  self : BytesCursor,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32 raise BufferError {
  guard offset >= 0 && len >= 0 && offset <= dst.length() - len else {
    raise InvalidRange("destination")
  }
  self.copy_to(dst.mut_view(start=offset, end=offset + len))
}

///|
pub fn BytesCursor::get_utf8(
  self : BytesCursor,
  n : Int32,
) -> String raise BufferError {
  require_bytes(n, self.remaining())
  let text = @utf8.decode(self.input.bytes[self.pos:self.pos + n]) catch {
    _ => raise InvalidUtf8
  }
  self.pos += n
  text
}

///|
pub extend BytesCursor with Buf::{
  remaining,
  has_remaining,
  chunk,
  chunk as remaining_bytes,
  chunk as into_remaining,
  advance,
  copy_to,
  copy_to_bytes,
  copy_to_bytes as split_to,
  get_u8,
  get_i8,
  get_u16_be,
  get_u16_le,
  get_u32_be,
  get_u32_le,
  get_u64_be,
  get_u64_le,
  get_i16_be,
  get_i16_le,
  get_i32_be,
  get_i32_le,
  get_i64_be,
  get_i64_le,
  get_f32_be,
  get_f32_le,
  get_f64_be,
  get_f64_le,
}
