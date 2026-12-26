///|
/// Count only confirmed reads against a 64-bit limit.
struct AsyncTake[R] {
  source : R
  mut left : Int64
}

///|
pub fn[R] AsyncTake::new(
  source : R,
  limit : Int64,
) -> AsyncTake[R] raise @io.IoError {
  guard limit >= 0 else { raise @io.io_error(InvalidInput, "AsyncTake") }
  { source, left: limit, }
}

///|
pub fn[R] AsyncTake::remaining(self : AsyncTake[R]) -> Int64 {
  self.left
}

///|
pub fn[R] AsyncTake::into_inner(self : AsyncTake[R]) -> R {
  self.source
}

///|
fn[R] AsyncTake::limit(
  self : AsyncTake[R],
  max_len : Int32,
) -> Int32 raise @io.IoError {
  guard max_len >= 0 else { raise @io.io_error(InvalidInput, "AsyncTake.read") }
  self.left.min(max_len.to_int64()).to_int()
}

///|
fn[R] AsyncTake::commit(
  self : AsyncTake[R],
  n : Int32,
  limit : Int32,
) -> Int32 raise @io.IoError {
  self.left -= @io.checked_count(n, limit, "AsyncTake.read").to_int64()
  n
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, max_len, "AsyncTake.read")
  let n = self.limit(max_len)
  if n == 0 {
    return 0
  }
  self.commit(self.source.read(dst, offset~, max_len=n), n)
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  @io.check_range(dst.length(), offset, max_len, "AsyncTake.read")
  let n = self.limit(max_len)
  if n == 0 {
    return Some(0)
  }
  guard self.source.poll_read(dst, offset~, max_len=n) is Some(count) else {
    return None
  }
  Some(self.commit(count, n))
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn poll_read_shared(
  self,
  max_len~,
) {
  let n = self.limit(max_len)
  if n == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  let part = self.source.poll_read_shared(max_len=n)
  if part is Some(bytes) {
    ignore(self.commit(bytes.len(), n))
  }
  part
}

///|
pub impl[R : AsyncRead] AsyncRead for AsyncTake[R] with fn try_read_shared(
  self,
  max_len~,
) {
  let n = self.limit(max_len)
  if n == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  let part = self.source.try_read_shared(max_len=n)
  if part is Some(bytes) {
    ignore(self.commit(bytes.len(), n))
  }
  part
}

///|
/// Start the second stream at the first nonempty request that reaches EOF.
struct AsyncChain[A, B] {
  first : A
  second : B
  mut exhausted : Bool
}

///|
pub fn[A, B] AsyncChain::new(first : A, second : B) -> AsyncChain[A, B] {
  { first, second, exhausted: false, }
}

///|
pub fn[A, B] AsyncChain::into_parts(self : AsyncChain[A, B]) -> (A, B) {
  (self.first, self.second)
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, max_len, "AsyncChain.read")
  if max_len == 0 {
    return 0
  }
  if !self.exhausted {
    let n = @io.checked_count(
      self.first.read(dst, offset~, max_len~),
      max_len,
      "AsyncChain.read",
    )
    if n > 0 {
      return n
    }
    self.exhausted = true
  }
  @io.checked_count(
    self.second.read(dst, offset~, max_len~),
    max_len,
    "AsyncChain.read",
  )
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  @io.check_range(dst.length(), offset, max_len, "AsyncChain.poll_read")
  if max_len == 0 {
    return Some(0)
  }
  if !self.exhausted {
    guard self.first.poll_read(dst, offset~, max_len~) is Some(n) else {
      return None
    }
    if n != 0 {
      return Some(@io.checked_count(n, max_len, "AsyncChain.poll_read"))
    }
    self.exhausted = true
  }
  guard self.second.poll_read(dst, offset~, max_len~) is Some(n) else {
    return None
  }
  Some(@io.checked_count(n, max_len, "AsyncChain.poll_read"))
}

///|
fn checked_shared(
  part : @buffer.SharedBytes?,
  max_len : Int32,
) -> @buffer.SharedBytes? raise @io.IoError {
  if part is Some(bytes) {
    ignore(@io.checked_count(bytes.len(), max_len, "AsyncChain.read_shared"))
  }
  part
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn poll_read_shared(
  self,
  max_len~,
) {
  guard max_len >= 0 else {
    raise @io.io_error(InvalidInput, "AsyncChain.read_shared")
  }
  if max_len == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  if !self.exhausted {
    let part = self.first.poll_read_shared(max_len~)
    guard part is Some(bytes) && bytes.is_empty() else {
      return checked_shared(part, max_len)
    }
    self.exhausted = true
  }
  checked_shared(self.second.poll_read_shared(max_len~), max_len)
}

///|
pub impl[A : AsyncRead, B : AsyncRead] AsyncRead for AsyncChain[A, B] with fn try_read_shared(
  self,
  max_len~,
) {
  guard max_len >= 0 else {
    raise @io.io_error(InvalidInput, "AsyncChain.read_shared")
  }
  if max_len == 0 {
    return Some(@buffer.SharedBytes::new())
  }
  if !self.exhausted {
    let part = self.first.try_read_shared(max_len~)
    guard part is Some(bytes) && bytes.is_empty() else {
      return checked_shared(part, max_len)
    }
    self.exhausted = true
  }
  checked_shared(self.second.try_read_shared(max_len~), max_len)
}
