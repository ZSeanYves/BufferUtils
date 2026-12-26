///|
/// Borrowed input cannot escape the call. Only shared writes may retain
/// bytes. A pending poll returns None and commits nothing.
pub(open) trait AsyncWrite {
  async fn write(Self, Bytes, offset~ : Int32, len~ : Int32) -> Int32
  fn poll_write(Self, Bytes, offset~ : Int32, len~ : Int32) -> Int32? raise = _
  async fn write_shared(Self, @buffer.SharedBytes) -> Int32 = _
  fn poll_write_shared(Self, @buffer.SharedBytes) -> Int32? raise = _
  /// True only if a cancelled pending write never commits any bytes.
  /// This permits cancelling backpressure waits without masking cancellation.
  fn is_write_cancel_safe(Self) -> Bool = _
  async fn write_all(Self, Bytes, offset? : Int32, len? : Int32) -> Unit = _
  async fn flush(Self) -> Unit
  async fn shutdown(Self) -> Unit = _
  async fn write_u8(Self, Byte) -> Unit = _
  async fn write_i8(Self, Int32) -> Unit = _
  async fn write_u16_be(Self, UInt16) -> Unit = _
  async fn write_u16_le(Self, UInt16) -> Unit = _
  async fn write_u32_be(Self, UInt32) -> Unit = _
  async fn write_u32_le(Self, UInt32) -> Unit = _
  async fn write_u64_be(Self, UInt64) -> Unit = _
  async fn write_u64_le(Self, UInt64) -> Unit = _
  async fn write_i16_be(Self, Int16) -> Unit = _
  async fn write_i16_le(Self, Int16) -> Unit = _
  async fn write_i32_be(Self, Int32) -> Unit = _
  async fn write_i32_le(Self, Int32) -> Unit = _
  async fn write_i64_be(Self, Int64) -> Unit = _
  async fn write_i64_le(Self, Int64) -> Unit = _
  async fn write_f32_be(Self, Float) -> Unit = _
  async fn write_f32_le(Self, Float) -> Unit = _
  async fn write_f64_be(Self, Double) -> Unit = _
  async fn write_f64_le(Self, Double) -> Unit = _
}

///|
impl AsyncWrite with fn poll_write(_, src, offset~, len~) {
  @io.check_range(src.length(), offset, len, "poll_write")
  None
}

///|
impl AsyncWrite with fn poll_write_shared(_, _) {
  None
}

///|
impl AsyncWrite with fn is_write_cancel_safe(_) {
  false
}

///|
impl AsyncWrite with fn write_shared(self, src) {
  let bytes = src.as_bytes_view()
  self.write(bytes.data(), offset=bytes.start_offset(), len=bytes.length())
}

///|
impl AsyncWrite with fn write_all(
  self,
  src,
  offset~ = 0,
  len~ = src.length() - offset,
) {
  @io.check_range(src.length(), offset, len, "write_all")
  write_chunk(self, Borrowed(src[offset:offset + len]))
}

///|
impl AsyncWrite with fn shutdown(self) {
  self.flush()
}

///|
pub async fn[W : AsyncWrite] write_all(w : W, src : Bytes) -> Unit {
  w.write_all(src)
}

///|
pub async fn[W : AsyncWrite] write_shared(
  w : W,
  src : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = src.len() - offset,
) -> Int32 {
  @io.check_range(src.len(), offset, len, "write_shared")
  if len == 0 {
    return 0
  }
  let part = src.slice(offset, offset + len)
  @io.checked_count(w.write_shared(part), len, "write_shared")
}

///|
pub async fn[W : AsyncWrite] write_all_shared(
  w : W,
  src : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = src.len() - offset,
) -> Unit {
  @io.check_range(src.len(), offset, len, "write_all_shared")
  write_chunk(w, Shared(src.as_bytes_view()[offset:offset + len]))
}

///|
#locals(put)
fn encode(
  width : Int32,
  put : (@buffer.BytesMut) -> Unit raise @buffer.BufferError,
) -> Bytes raise @io.IoError {
  let data = try! @buffer.BytesMut::new(capacity=width)
  put(data) catch {
    _ => raise @io.io_error(InvalidInput, "write scalar")
  }
  data.freeze().to_bytes()
}

///|
impl AsyncWrite with fn write_u8(self, x) {
  self.write_all(encode(1, b => b.put_u8(x)))
}

///|
impl AsyncWrite with fn write_i8(self, x) {
  self.write_all(encode(1, b => b.put_i8(x)))
}

///|
impl AsyncWrite with fn write_u16_be(self, x) {
  self.write_all(encode(2, b => b.put_u16_be(x)))
}

///|
impl AsyncWrite with fn write_u16_le(self, x) {
  self.write_all(encode(2, b => b.put_u16_le(x)))
}

///|
impl AsyncWrite with fn write_u32_be(self, x) {
  self.write_all(encode(4, b => b.put_u32_be(x)))
}

///|
impl AsyncWrite with fn write_u32_le(self, x) {
  self.write_all(encode(4, b => b.put_u32_le(x)))
}

///|
impl AsyncWrite with fn write_u64_be(self, x) {
  self.write_all(encode(8, b => b.put_u64_be(x)))
}

///|
impl AsyncWrite with fn write_u64_le(self, x) {
  self.write_all(encode(8, b => b.put_u64_le(x)))
}

///|
impl AsyncWrite with fn write_i16_be(self, x) {
  self.write_all(encode(2, b => b.put_i16_be(x)))
}

///|
impl AsyncWrite with fn write_i16_le(self, x) {
  self.write_all(encode(2, b => b.put_i16_le(x)))
}

///|
impl AsyncWrite with fn write_i32_be(self, x) {
  self.write_all(encode(4, b => b.put_i32_be(x)))
}

///|
impl AsyncWrite with fn write_i32_le(self, x) {
  self.write_all(encode(4, b => b.put_i32_le(x)))
}

///|
impl AsyncWrite with fn write_i64_be(self, x) {
  self.write_all(encode(8, b => b.put_i64_be(x)))
}

///|
impl AsyncWrite with fn write_i64_le(self, x) {
  self.write_all(encode(8, b => b.put_i64_le(x)))
}

///|
impl AsyncWrite with fn write_f32_be(self, x) {
  self.write_all(encode(4, b => b.put_f32_be(x)))
}

///|
impl AsyncWrite with fn write_f32_le(self, x) {
  self.write_all(encode(4, b => b.put_f32_le(x)))
}

///|
impl AsyncWrite with fn write_f64_be(self, x) {
  self.write_all(encode(8, b => b.put_f64_be(x)))
}

///|
impl AsyncWrite with fn write_f64_le(self, x) {
  self.write_all(encode(8, b => b.put_f64_le(x)))
}
