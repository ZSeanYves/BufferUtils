///|
/// A reader permanently at EOF.
enum Empty {
  Empty
}

///|
pub fn Empty::new() -> Empty {
  Empty
}

///|
pub impl Read for Empty with fn read(_, dst, offset, len) {
  check_range(dst.length(), offset, len, "Empty.read")
  0
}

///|
pub impl BufRead for Empty with fn fill_buf(_) {
  []
}

///|
pub impl BufRead for Empty with fn consume(_, n) {
  check_range(0, 0, n, "consume")
}

///|
struct Repeat(Byte)

///|
pub fn Repeat::new(byte : Byte) -> Repeat {
  Repeat(byte)
}

///|
pub impl Read for Repeat with fn read(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "Repeat.read")
  dst.fill(self.0, start=offset, end=offset + len)
  len
}

///|
/// Restrict the source to at most this many bytes, across short reads.
struct Take[R] {
  source : R
  mut left : Int64
}

///|
pub fn[R] Take::new(source : R, limit : Int64) -> Take[R] raise IoError {
  guard limit >= 0 else { raise io_error(InvalidInput, "Take") }
  { source, left: limit, }
}

///|
pub fn[R] Take::remaining(self : Take[R]) -> Int64 {
  self.left
}

///|
pub fn[R] Take::into_inner(self : Take[R]) -> R {
  self.source
}

///|
pub impl[R : Read] Read for Take[R] with fn read(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "Take.read")
  let capped = self.left.min(len.to_int64()).to_int()
  if capped == 0 {
    return 0
  }
  let n = checked_count(
    self.source.read(dst, offset, capped),
    capped,
    "Take.read",
  )
  self.left -= n.to_int64()
  n
}

///|
pub impl[R : Read] Read for Take[R] with fn try_read_shared(self, len) {
  guard len >= 0 else { raise io_error(InvalidInput, "Take.try_read_shared") }
  let capped = self.left.min(len.to_int64()).to_int()
  if capped == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  let part = self.source.try_read_shared(capped)
  if part is Some(bytes) {
    self.left -= checked_count(bytes.len(), capped, "Take.try_read_shared").to_int64()
  }
  part
}

///|
/// Switch streams only when a nonempty request reaches the first EOF.
struct Chain[A, B] {
  first : A
  second : B
  mut at_second : Bool
}

///|
pub fn[A, B] Chain::new(first : A, second : B) -> Chain[A, B] {
  { first, second, at_second: false, }
}

///|
pub fn[A, B] Chain::into_parts(self : Chain[A, B]) -> (A, B) {
  (self.first, self.second)
}

///|
pub impl[A : Read, B : Read] Read for Chain[A, B] with fn read(
  self,
  dst,
  offset,
  len,
) {
  check_range(dst.length(), offset, len, "Chain.read")
  if len == 0 {
    return 0
  }
  if !self.at_second {
    let n = checked_count(self.first.read(dst, offset, len), len, "Chain.read")
    if n != 0 {
      return n
    }
    self.at_second = true
  }
  checked_count(self.second.read(dst, offset, len), len, "Chain.read")
}

///|
pub impl[A : Read, B : Read] Read for Chain[A, B] with fn try_read_shared(
  self,
  len,
) {
  guard len >= 0 else { raise io_error(InvalidInput, "Chain.try_read_shared") }
  if len == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  if !self.at_second {
    guard self.first.try_read_shared(len) is Some(bytes) else { return None }
    if !bytes.is_empty() {
      ignore(checked_count(bytes.len(), len, "Chain.try_read_shared"))
      return Some(bytes)
    }
    self.at_second = true
  }
  let part = self.second.try_read_shared(len)
  if part is Some(bytes) {
    ignore(checked_count(bytes.len(), len, "Chain.try_read_shared"))
  }
  part
}
