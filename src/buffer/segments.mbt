///|
/// A queue of nonempty shared byte ranges. Appends coalesce adjacent
/// ranges, and scalar reads can cross allocation boundaries.
///
/// ```mbt check
/// test {
///   let frames = @buffer.SegmentedBuf::new()
///   frames.push(@buffer.SharedBytes::from_bytes(b"\x01"))
///   frames.push(@buffer.SharedBytes::from_bytes(b"\x02tail"))
///   assert_eq(@buffer.Buf::get_u16_be(frames).to_int(), 258)
///   assert_eq(frames.chunk().to_bytes(), b"tail")
/// }
/// ```
struct SegmentedBuf {
  parts : @deque.Deque[SharedBytes]
  mut len : Int32
}

///|
pub fn SegmentedBuf::new() -> SegmentedBuf {
  { parts: @deque.Deque([]), len: 0, }
}

///|
pub fn SegmentedBuf::push(
  self : SegmentedBuf,
  part : SharedBytes,
) -> Unit raise BufferError {
  if part.is_empty() {
    return
  }
  guard part.len() <= 0x7fffffff - self.len else {
    raise CapacityOverflow(self.len, part.len())
  }
  let count = self.parts.length()
  if count > 0 && self.parts[count - 1].try_join(part) is Some(joined) {
    self.parts[count - 1] = joined
  } else {
    self.parts.push_back(part)
  }
  self.len += part.len()
}

///|
pub impl Buf for SegmentedBuf with fn remaining(self) {
  self.len
}

///|
pub impl Buf for SegmentedBuf with fn chunk(self) {
  if self.len == 0 {
    SharedBytes::new()
  } else {
    self.parts[0]
  }
}

///|
pub impl Buf for SegmentedBuf with fn advance(self, n) {
  require_bytes(n, self.len)
  for left = n; left > 0; {
    let head = self.parts[0]
    if left < head.len() {
      self.parts[0] = { bytes: head.bytes[left:], }
      break
    }
    ignore(self.parts.pop_front())
    continue left - head.len()
  }
  self.len -= n
}

///|
pub extend SegmentedBuf with Buf::{
  remaining,
  has_remaining,
  chunk,
  advance,
  copy_to,
  copy_to_bytes,
}
