///|
#derive(Eq, @debug.Debug)
pub(all) enum SeekFrom {
  Start(Int64)
  Current(Int64)
  End(Int64)
}

///|
/// Resolve a request from an in-memory or file cursor without overflowing.
pub fn SeekFrom::resolve(
  self : SeekFrom,
  current~ : Int64,
  end~ : Int64,
) -> Int64 raise IoError {
  let (base, delta) = match self {
    Start(pos) => (0L, pos)
    Current(delta) => (current, delta)
    End(delta) => (end, delta)
  }
  guard base >= 0 && delta >= -base && delta <= 0x7fffffffffffffffL - base else {
    raise io_error(InvalidInput, "seek")
  }
  base + delta
}

///|
/// Convert a logical request to the underlying position after read-ahead.
pub fn SeekFrom::adjust_for_buffer(
  self : SeekFrom,
  unread : Int32,
) -> SeekFrom raise IoError {
  guard self is Current(delta) else { return self }
  let ahead = unread.to_int64()
  guard unread >= 0 && delta >= -9223372036854775808L + ahead else {
    raise io_error(InvalidInput, "seek")
  }
  Current(delta - ahead)
}

///|
pub(open) trait Seek {
  fn seek(Self, SeekFrom) -> Int64 raise IoError
  fn stream_position(Self) -> Int64 raise IoError = _
  fn rewind(Self) -> Unit raise IoError = _
}

///|
impl Seek with fn stream_position(self) {
  self.seek(Current(0))
}

///|
impl Seek with fn rewind(self) {
  ignore(self.seek(Start(0)))
}

///|
/// Close is idempotent. A failed close may still invalidate the resource.
pub(open) trait Close {
  fn close(Self) -> Unit raise IoError
  fn is_closed(Self) -> Bool
}
