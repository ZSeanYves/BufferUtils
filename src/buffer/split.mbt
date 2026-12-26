///|
fn BytesMut::adopt(self : BytesMut, bytes : SharedBytes) -> Unit {
  self.storage = Shared(bytes.bytes.data(), reserved_end=0)
  self.start = bytes.bytes.start_offset()
  self.end = self.start + bytes.len()
}

///|
fn BytesMut::try_join(self : BytesMut, other : SharedBytes) -> Bool {
  guard self.storage is Shared(bytes, ..) else { return false }
  if self.is_empty() {
    self.adopt(other)
    return true
  }
  guard other.follows(bytes, self.end) else { return false }
  self.end += other.len()
  true
}

///|
/// Remove and return a mutable prefix. Either side may subsequently be
/// modified without invalidating the other.
pub fn BytesMut::split_to(
  self : BytesMut,
  n : Int32,
) -> BytesMut raise BufferError {
  let head = Buf::copy_to_bytes(self, n)
  BytesMut::from_range(head.bytes, self.limit)
}

///|
pub fn BytesMut::split(self : BytesMut) -> BytesMut raise BufferError {
  self.split_to(self.len())
}

///|
pub fn BytesMut::split_off(
  self : BytesMut,
  at : Int32,
) -> BytesMut raise BufferError {
  guard at >= 0 && at <= self.len() else { raise InvalidRange("split_off") }
  if at == self.len() {
    return BytesMut::new(max_capacity=self.limit)
  }
  let tail = self.freeze().bytes[at:]
  self.end = self.start + at
  BytesMut::from_range(tail, self.limit)
}

///|
/// Recombine adjacent pieces when possible. The other handle stays valid.
pub fn BytesMut::try_unsplit(self : BytesMut, other : BytesMut) -> Bool {
  if other.is_empty() {
    return true
  }
  guard other.len() <= self.remaining_mut() &&
    other.storage is Shared(bytes, ..) else {
    return false
  }
  self.try_join(SharedBytes::from_bytes(bytes[other.start:other.end]))
}

///|
pub fn BytesMut::unsplit(
  self : BytesMut,
  other : BytesMut,
) -> Unit raise BufferError {
  if !self.try_unsplit(other) {
    self.put_slice(other.view())
  }
}

///|
pub impl Buf for BytesMut with fn remaining(self) {
  self.len()
}

///|
pub impl Buf for BytesMut with fn chunk(self) {
  self.freeze()
}

///|
pub impl Buf for BytesMut with fn advance(self, n) {
  require_bytes(n, self.len())
  self.start += n
}

///|
pub impl Buf for BytesMut with fn copy_to(self, dst) {
  let n = dst.length().min(self.len())
  dst.blit_from_array(self.view()[:n])
  self.start += n
  n
}

///|
pub extend BytesMut with Buf::{advance, copy_to, copy_to_bytes}
