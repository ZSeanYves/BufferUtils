///|
pub impl BufMut for BytesMut with fn put_byte(self, byte) {
  let data = self.writable(1)
  data[self.end] = byte
  self.end += 1
}

///|
pub impl BufMut for BytesMut with fn put_slice(self, src) {
  if !src.is_empty() {
    let data = self.writable(src.length())
    data.mut_view(start=self.end).blit_from_array(src)
    self.end += src.length()
  }
}

///|
pub impl BufMut for BytesMut with fn put_bytes_view(self, src) {
  if !src.is_empty() {
    let data = self.writable(src.length())
    data.blit_from_bytesview(self.end, src)
    self.end += src.length()
  }
}

///|
pub impl BufMut for BytesMut with fn put_bytes(self, src) {
  if src.is_empty() {
    return
  }
  self.check_growth(src.len())
  if self.capacity() == 0 {
    self.adopt(src)
  } else if !self.try_join(src) {
    self.put_bytes_view(src.bytes)
  }
}

///|
pub fn BytesMut::put_utf8(
  self : BytesMut,
  text : StringView,
) -> Unit raise BufferError {
  self.put_bytes_view(@utf8.encode(text))
}

///|
/// These fixed-width writes are bounded by writable(width). The start and
/// end offsets can change during growth, so fetch the offset afterwards.
pub impl BufMut for BytesMut with fn put_u16_be(self, n) {
  let data = self.writable(2)
  data.unsafe_write_uint16_be(self.end, n)
  self.end += 2
}

///|
pub impl BufMut for BytesMut with fn put_u16_le(self, n) {
  let data = self.writable(2)
  data.unsafe_write_uint16_le(self.end, n)
  self.end += 2
}

///|
pub impl BufMut for BytesMut with fn put_u32_be(self, n) {
  let data = self.writable(4)
  data.unsafe_write_uint32_be(self.end, n)
  self.end += 4
}

///|
pub impl BufMut for BytesMut with fn put_u32_le(self, n) {
  let data = self.writable(4)
  data.unsafe_write_uint32_le(self.end, n)
  self.end += 4
}

///|
pub impl BufMut for BytesMut with fn put_u64_be(self, n) {
  let data = self.writable(8)
  data.unsafe_write_uint64_be(self.end, n)
  self.end += 8
}

///|
pub impl BufMut for BytesMut with fn put_u64_le(self, n) {
  let data = self.writable(8)
  data.unsafe_write_uint64_le(self.end, n)
  self.end += 8
}

///|
pub extend BytesMut with BufMut::{
  remaining_mut,
  has_remaining_mut,
  reserve,
  freeze,
  put_byte,
  put_byte as put_u8,
  put_bytes,
  put_bytes_view,
  put_slice,
  put_i8,
  put_u16_be,
  put_u16_le,
  put_u32_be,
  put_u32_le,
  put_u64_be,
  put_u64_le,
  put_i16_be,
  put_i16_le,
  put_i32_be,
  put_i32_le,
  put_i64_be,
  put_i64_le,
  put_f32_be,
  put_f32_le,
  put_f64_be,
  put_f64_le,
}
