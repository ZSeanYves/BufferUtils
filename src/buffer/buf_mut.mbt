///|
/// A destination that can check the complete write before accepting a field.
/// Implementations preserve the old contents on a capacity error.
pub(open) trait BufMut {
  fn remaining_mut(Self) -> Int32
  fn reserve(Self, Int32) -> Unit raise BufferError
  fn put_byte(Self, Byte) -> Unit raise BufferError
  fn put_slice(Self, ArrayView[Byte]) -> Unit raise BufferError
  fn put_bytes(Self, SharedBytes) -> Unit raise BufferError = _
  fn put_bytes_view(Self, BytesView) -> Unit raise BufferError = _
  fn has_remaining_mut(Self) -> Bool = _
  fn put_i8(Self, Int32) -> Unit raise BufferError = _
  fn put_u16_be(Self, UInt16) -> Unit raise BufferError = _
  fn put_u16_le(Self, UInt16) -> Unit raise BufferError = _
  fn put_u32_be(Self, UInt32) -> Unit raise BufferError = _
  fn put_u32_le(Self, UInt32) -> Unit raise BufferError = _
  fn put_u64_be(Self, UInt64) -> Unit raise BufferError = _
  fn put_u64_le(Self, UInt64) -> Unit raise BufferError = _
  fn put_i16_be(Self, Int16) -> Unit raise BufferError = _
  fn put_i16_le(Self, Int16) -> Unit raise BufferError = _
  fn put_i32_be(Self, Int32) -> Unit raise BufferError = _
  fn put_i32_le(Self, Int32) -> Unit raise BufferError = _
  fn put_i64_be(Self, Int64) -> Unit raise BufferError = _
  fn put_i64_le(Self, Int64) -> Unit raise BufferError = _
  fn put_f32_be(Self, Float) -> Unit raise BufferError = _
  fn put_f32_le(Self, Float) -> Unit raise BufferError = _
  fn put_f64_be(Self, Double) -> Unit raise BufferError = _
  fn put_f64_le(Self, Double) -> Unit raise BufferError = _
  fn freeze(Self) -> SharedBytes
}

///|
impl BufMut with fn has_remaining_mut(self) {
  self.remaining_mut() > 0
}

///|
impl BufMut with fn put_bytes(self, src) {
  self.put_slice(src.view())
}

///|
impl BufMut with fn put_bytes_view(self, bytes) {
  self.put_bytes(SharedBytes::from_bytes(bytes))
}

///|
impl BufMut with fn put_i8(self, x) {
  guard x >= -128 && x <= 127 else { raise InvalidRange("i8") }
  self.put_byte(x.to_byte())
}

///|
impl BufMut with fn put_u16_be(self, x) {
  self.put_slice([(x >> 8).to_byte(), x.to_byte()])
}

///|
impl BufMut with fn put_u16_le(self, x) {
  self.put_slice([x.to_byte(), (x >> 8).to_byte()])
}

///|
impl BufMut with fn put_u32_be(self, x) {
  self.put_slice([
    (x >> 24).to_byte(),
    (x >> 16).to_byte(),
    (x >> 8).to_byte(),
    x.to_byte(),
  ])
}

///|
impl BufMut with fn put_u32_le(self, x) {
  self.put_slice([
    x.to_byte(),
    (x >> 8).to_byte(),
    (x >> 16).to_byte(),
    (x >> 24).to_byte(),
  ])
}

///|
impl BufMut with fn put_u64_be(self, x) {
  self.put_bytes_view(x.to_be_bytes())
}

///|
impl BufMut with fn put_u64_le(self, x) {
  self.put_bytes_view(x.to_le_bytes())
}

///|
impl BufMut with fn put_i16_be(self, x) {
  self.put_u16_be(x.reinterpret_as_uint16())
}

///|
impl BufMut with fn put_i16_le(self, x) {
  self.put_u16_le(x.reinterpret_as_uint16())
}

///|
impl BufMut with fn put_i32_be(self, x) {
  self.put_u32_be(x.reinterpret_as_uint())
}

///|
impl BufMut with fn put_i32_le(self, x) {
  self.put_u32_le(x.reinterpret_as_uint())
}

///|
impl BufMut with fn put_i64_be(self, x) {
  self.put_u64_be(x.reinterpret_as_uint64())
}

///|
impl BufMut with fn put_i64_le(self, x) {
  self.put_u64_le(x.reinterpret_as_uint64())
}

///|
impl BufMut with fn put_f32_be(self, x) {
  self.put_u32_be(x.reinterpret_as_uint())
}

///|
impl BufMut with fn put_f32_le(self, x) {
  self.put_u32_le(x.reinterpret_as_uint())
}

///|
impl BufMut with fn put_f64_be(self, x) {
  self.put_u64_be(x.reinterpret_as_uint64())
}

///|
impl BufMut with fn put_f64_le(self, x) {
  self.put_u64_le(x.reinterpret_as_uint64())
}
