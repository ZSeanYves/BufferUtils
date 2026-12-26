///|
/// A reader borrows its destination until it returns. Polling never waits.
/// None means pending or unsupported, and must leave input untouched.
/// Some(0) or an empty shared range is EOF for a nonempty request.
pub(open) trait AsyncRead {
  async fn read(Self, FixedArray[Byte], offset? : Int32, max_len? : Int32) -> Int32
  fn poll_read(Self, FixedArray[Byte], offset~ : Int32, max_len~ : Int32) -> Int32? raise = _
  fn poll_read_shared(Self, max_len~ : Int32) -> @buffer.SharedBytes? raise = _
  /// Returning None selects the reusable scratch buffer path.
  async fn try_read_shared(Self, max_len~ : Int32) -> @buffer.SharedBytes? = _
  async fn read_exact(Self, FixedArray[Byte], offset? : Int32, len? : Int32) -> Unit = _
  async fn read_to_end(Self) -> Bytes = _
  async fn read_u8(Self) -> Byte = _
  async fn read_i8(Self) -> Int32 = _
  async fn read_u16_be(Self) -> UInt16 = _
  async fn read_u16_le(Self) -> UInt16 = _
  async fn read_u32_be(Self) -> UInt32 = _
  async fn read_u32_le(Self) -> UInt32 = _
  async fn read_u64_be(Self) -> UInt64 = _
  async fn read_u64_le(Self) -> UInt64 = _
  async fn read_i16_be(Self) -> Int16 = _
  async fn read_i16_le(Self) -> Int16 = _
  async fn read_i32_be(Self) -> Int32 = _
  async fn read_i32_le(Self) -> Int32 = _
  async fn read_i64_be(Self) -> Int64 = _
  async fn read_i64_le(Self) -> Int64 = _
  async fn read_f32_be(Self) -> Float = _
  async fn read_f32_le(Self) -> Float = _
  async fn read_f64_be(Self) -> Double = _
  async fn read_f64_le(Self) -> Double = _
}

///|
impl AsyncRead with fn poll_read(_, dst, offset~, max_len~) {
  @io.check_range(dst.length(), offset, max_len, "poll_read")
  None
}

///|
impl AsyncRead with fn poll_read_shared(_, max_len~) {
  guard max_len >= 0 else {
    raise @io.io_error(InvalidInput, "poll_read_shared")
  }
  None
}

///|
impl AsyncRead with fn try_read_shared(_, max_len~) {
  guard max_len >= 0 else {
    raise @io.io_error(InvalidInput, "try_read_shared")
  }
  None
}

///|
impl AsyncRead with fn read_exact(
  self,
  dst,
  offset~ = 0,
  len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, len, "read_exact")
  let mut done = 0
  let mut reads = 0
  while done < len {
    let n = read_some(self, dst, offset + done, len - done, done.to_int64())
    if n == 0 {
      raise @io.io_error(UnexpectedEof, "read_exact", progress=done.to_int64())
    }
    done += n
    reads += 1
    if should_yield(reads) {
      @async.pause()
      reads = 0
    }
  }
}

///|
async fn[R : AsyncRead] read_some(
  r : R,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
  done : Int64,
) -> Int32 {
  for ;; {
    let n = try {
      match r.poll_read(dst, offset~, max_len=len) {
        Some(n) => n
        None => r.read(dst, offset~, max_len=len)
      }
    } catch {
      @io.IoError::Io(_) as e => {
        retry(e, done)
        continue
      }
      e => raise e
    }
    return @io.checked_count(n, len, "read", progress=done)
  }
}

///|
/// An immediately interrupted primitive can otherwise spin indefinitely
/// on the single event-loop thread.
async fn retry(error : @io.IoError, done : Int64) -> Unit {
  error.retry_or_raise(done)
  @async.pause()
}

///|
impl AsyncRead with fn read_to_end(self) {
  read_to_shared_bytes(self).to_bytes()
}

///|
pub async fn[R : AsyncRead] read_to_end(r : R) -> Bytes {
  r.read_to_end()
}

///|
/// Decode with the same portable, alignment-independent scalar codecs as Buf.
async fn[R : AsyncRead] field(r : R, width : Int32) -> @buffer.BytesCursor {
  let data = FixedArray::make(width, b'\x00')
  r.read_exact(data)
  @buffer.SharedBytes::from_bytes(data.unsafe_reinterpret_as_bytes()).cursor()
}

///|
impl AsyncRead with fn read_u8(self) {
  field(self, 1).get_u8()
}

///|
impl AsyncRead with fn read_i8(self) {
  field(self, 1).get_i8()
}

///|
impl AsyncRead with fn read_u16_be(self) {
  field(self, 2).get_u16_be()
}

///|
impl AsyncRead with fn read_u16_le(self) {
  field(self, 2).get_u16_le()
}

///|
impl AsyncRead with fn read_u32_be(self) {
  field(self, 4).get_u32_be()
}

///|
impl AsyncRead with fn read_u32_le(self) {
  field(self, 4).get_u32_le()
}

///|
impl AsyncRead with fn read_u64_be(self) {
  field(self, 8).get_u64_be()
}

///|
impl AsyncRead with fn read_u64_le(self) {
  field(self, 8).get_u64_le()
}

///|
impl AsyncRead with fn read_i16_be(self) {
  field(self, 2).get_i16_be()
}

///|
impl AsyncRead with fn read_i16_le(self) {
  field(self, 2).get_i16_le()
}

///|
impl AsyncRead with fn read_i32_be(self) {
  field(self, 4).get_i32_be()
}

///|
impl AsyncRead with fn read_i32_le(self) {
  field(self, 4).get_i32_le()
}

///|
impl AsyncRead with fn read_i64_be(self) {
  field(self, 8).get_i64_be()
}

///|
impl AsyncRead with fn read_i64_le(self) {
  field(self, 8).get_i64_le()
}

///|
impl AsyncRead with fn read_f32_be(self) {
  field(self, 4).get_f32_be()
}

///|
impl AsyncRead with fn read_f32_le(self) {
  field(self, 4).get_f32_le()
}

///|
impl AsyncRead with fn read_f64_be(self) {
  field(self, 8).get_f64_be()
}

///|
impl AsyncRead with fn read_f64_le(self) {
  field(self, 8).get_f64_le()
}
