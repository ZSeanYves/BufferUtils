///|
/// A consuming byte source. A nonempty source must expose a nonempty
/// contiguous prefix. Advancing within the reported length must succeed.
pub(open) trait Buf {
  fn remaining(Self) -> Int32
  fn chunk(Self) -> SharedBytes
  fn advance(Self, Int32) -> Unit raise BufferError
  fn has_remaining(Self) -> Bool = _
  fn copy_to(Self, MutArrayView[Byte]) -> Int32 = _
  fn copy_to_bytes(Self, Int32) -> SharedBytes raise BufferError = _
  fn get_u8(Self) -> Byte raise BufferError = _
  fn get_i8(Self) -> Int32 raise BufferError = _
  fn get_u16_be(Self) -> UInt16 raise BufferError = _
  fn get_u16_le(Self) -> UInt16 raise BufferError = _
  fn get_u32_be(Self) -> UInt32 raise BufferError = _
  fn get_u32_le(Self) -> UInt32 raise BufferError = _
  fn get_u64_be(Self) -> UInt64 raise BufferError = _
  fn get_u64_le(Self) -> UInt64 raise BufferError = _
  fn get_i16_be(Self) -> Int16 raise BufferError = _
  fn get_i16_le(Self) -> Int16 raise BufferError = _
  fn get_i32_be(Self) -> Int32 raise BufferError = _
  fn get_i32_le(Self) -> Int32 raise BufferError = _
  fn get_i64_be(Self) -> Int64 raise BufferError = _
  fn get_i64_le(Self) -> Int64 raise BufferError = _
  fn get_f32_be(Self) -> Float raise BufferError = _
  fn get_f32_le(Self) -> Float raise BufferError = _
  fn get_f64_be(Self) -> Double raise BufferError = _
  fn get_f64_le(Self) -> Double raise BufferError = _
}

///|
fn require_bytes(count : Int32, remaining : Int32) -> Unit raise BufferError {
  guard count >= 0 && count <= remaining else {
    raise Underflow(count, remaining)
  }
}

///|
impl Buf with fn has_remaining(self) {
  self.remaining() > 0
}

///|
impl Buf with fn copy_to(self, dst) {
  let size = dst.length().min(self.remaining())
  let mut done = 0
  while done < size {
    let span = self.chunk().view()
    let n = span.length().min(size - done)
    guard! n > 0
    dst.blit_from_array(span[:n], dst_offset=done)
    try! self.advance(n)
    done += n
  }
  done
}

///|
/// Validate the whole request before consuming even the first fragment.
/// Only fields that straddle chunks need scratch storage.
impl Buf with fn copy_to_bytes(self, count) {
  require_bytes(count, self.remaining())
  if count == 0 {
    return SharedBytes::new()
  }
  let head = self.chunk()
  if count <= head.len() {
    self.advance(count)
    return { bytes: head.bytes[:count], }
  }
  let tmp = FixedArray::make(count, b'\x00')
  let copied = self.copy_to(tmp.mut_view())
  guard! copied == count
  SharedBytes::from_bytes(tmp.unsafe_reinterpret_as_bytes())
}

///|
impl Buf with fn get_u8(self) {
  self.copy_to_bytes(1).bytes[0]
}

///|
impl Buf with fn get_i8(self) {
  self.get_u8().to_int() << 24 >> 24
}

///|
impl Buf with fn get_u16_be(self) {
  guard! self.copy_to_bytes(2).bytes is [u16be(n)]
  n.to_uint16()
}

///|
impl Buf with fn get_u16_le(self) {
  guard! self.copy_to_bytes(2).bytes is [u16le(n)]
  n.to_uint16()
}

///|
impl Buf with fn get_u32_be(self) {
  guard! self.copy_to_bytes(4).bytes is [u32be(n)]
  n
}

///|
impl Buf with fn get_u32_le(self) {
  guard! self.copy_to_bytes(4).bytes is [u32le(n)]
  n
}

///|
impl Buf with fn get_u64_be(self) {
  guard! self.copy_to_bytes(8).bytes is [u64be(n)]
  n
}

///|
impl Buf with fn get_u64_le(self) {
  guard! self.copy_to_bytes(8).bytes is [u64le(n)]
  n
}

///|
impl Buf with fn get_i16_be(self) {
  Int16::reinterpret_from_uint16(self.get_u16_be())
}

///|
impl Buf with fn get_i16_le(self) {
  Int16::reinterpret_from_uint16(self.get_u16_le())
}

///|
impl Buf with fn get_i32_be(self) {
  self.get_u32_be().reinterpret_as_int()
}

///|
impl Buf with fn get_i32_le(self) {
  self.get_u32_le().reinterpret_as_int()
}

///|
impl Buf with fn get_i64_be(self) {
  self.get_u64_be().reinterpret_as_int64()
}

///|
impl Buf with fn get_i64_le(self) {
  self.get_u64_le().reinterpret_as_int64()
}

///|
impl Buf with fn get_f32_be(self) {
  Float::reinterpret_from_uint(self.get_u32_be())
}

///|
impl Buf with fn get_f32_le(self) {
  Float::reinterpret_from_uint(self.get_u32_le())
}

///|
impl Buf with fn get_f64_be(self) {
  self.get_u64_be().reinterpret_as_double()
}

///|
impl Buf with fn get_f64_le(self) {
  self.get_u64_le().reinterpret_as_double()
}
