///|
/// Concatenate cursors. A field may begin in the first and end in the second.
struct BufChain[A, B] {
  left : A
  right : B
}

///|
pub fn[A, B] BufChain::new(left : A, right : B) -> BufChain[A, B] {
  { left, right, }
}

///|
pub fn[A, B] BufChain::into_parts(self : BufChain[A, B]) -> (A, B) {
  (self.left, self.right)
}

///|
pub impl[A : Buf, B : Buf] Buf for BufChain[A, B] with fn remaining(self) {
  let left = self.left.remaining()
  left + self.right.remaining().min(0x7fffffff - left)
}

///|
pub impl[A : Buf, B : Buf] Buf for BufChain[A, B] with fn chunk(self) {
  if self.left.has_remaining() {
    self.left.chunk()
  } else {
    self.right.chunk()
  }
}

///|
pub impl[A : Buf, B : Buf] Buf for BufChain[A, B] with fn advance(self, n) {
  require_bytes(n, Buf::remaining(self))
  let prefix = n.min(self.left.remaining())
  if prefix > 0 {
    self.left.advance(prefix)
  }
  if prefix < n {
    self.right.advance(n - prefix)
  }
}

///|
/// A non-owning limit. `into_inner` leaves the rest of the source accessible.
struct BufTake[B] {
  source : B
  mut left : Int32
}

///|
pub fn[B] BufTake::new(
  source : B,
  limit : Int32,
) -> BufTake[B] raise BufferError {
  guard limit >= 0 else { raise InvalidRange("limit") }
  { source, left: limit, }
}

///|
pub fn[B] BufTake::into_inner(self : BufTake[B]) -> B {
  self.source
}

///|
pub fn[B] BufTake::limit(self : BufTake[B]) -> Int32 {
  self.left
}

///|
pub impl[B : Buf] Buf for BufTake[B] with fn remaining(self) {
  self.left.min(self.source.remaining())
}

///|
pub impl[B : Buf] Buf for BufTake[B] with fn chunk(self) {
  if self.left == 0 {
    return SharedBytes::new()
  }
  let head = self.source.chunk()
  { bytes: head.bytes[:self.left], }
}

///|
pub impl[B : Buf] Buf for BufTake[B] with fn advance(self, n) {
  require_bytes(n, Buf::remaining(self))
  self.source.advance(n)
  self.left -= n
}
