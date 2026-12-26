///|
/// A primitive read initializes a prefix of the requested destination. Zero
/// means EOF for a nonempty request. The destination must not escape.
pub(open) trait Read {
  fn read(Self, FixedArray[Byte], Int32, Int32) -> Int32 raise IoError
  fn read_fixed(Self, FixedArray[Byte], Int32, Int32) -> Int32 raise IoError = _
  fn read_array(Self, MutArrayView[Byte]) -> Int32 raise IoError = _
  fn read_exact(Self, MutArrayView[Byte]) -> Unit raise IoError = _
  fn read_vectored(Self, ArrayView[IoSliceMut]) -> Int32 raise IoError = _
  fn is_read_vectored(Self) -> Bool = _
  /// None leaves the source untouched. An empty range is EOF.
  fn try_read_shared(Self, Int32) -> @buffer.SharedBytes? raise IoError = _
  fn take_remaining_shared(Self) -> @buffer.SharedBytes? raise IoError = _
}

///|
impl Read with fn try_read_shared(_, max_len) {
  if max_len < 0 {
    raise io_error(InvalidInput, "try_read_shared")
  }
  None
}

///|
impl Read with fn take_remaining_shared(_) {
  None
}

///|
impl Read with fn read_fixed(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "read_fixed")
  checked_count(self.read(dst, offset, len), len, "read_fixed")
}

///|
impl Read with fn read_array(self, dst) {
  if dst.is_empty() {
    return 0
  }
  let temp = FixedArray::make(dst.length().min(DEFAULT_CAPACITY), b'\x00')
  let n = checked_count(
    self.read(temp, 0, temp.length()),
    temp.length(),
    "read_array",
  )
  dst.blit_from_array(temp[:n])
  n
}

///|
impl Read with fn read_exact(self, dst) {
  if dst.is_empty() {
    return
  }
  let temp = FixedArray::make(dst.length().min(DEFAULT_CAPACITY), b'\x00')
  complete("read_exact", dst.length(), UnexpectedEof, (pos, left) => {
    let requested = left.min(temp.length())
    let n = checked_count(
      self.read(temp, 0, requested),
      requested,
      "read_exact",
    )
    dst.blit_from_array(temp[:n], dst_offset=pos)
    n
  })
}

///|
impl Read with fn read_vectored(self, segments) {
  for part in segments {
    if !part.is_empty() {
      return self.read_fixed(part.data(), part.offset(), part.len())
    }
  }
  0
}

///|
impl Read with fn is_read_vectored(_) {
  false
}

///|
pub fn[R : Read] read_exact_fixed(
  r : R,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Unit raise IoError {
  check_range(dst.length(), offset, len, "read_exact_fixed")
  complete("read_exact_fixed", len, UnexpectedEof, (pos, left) => {
    r.read(dst, offset + pos, left)
  })
}
