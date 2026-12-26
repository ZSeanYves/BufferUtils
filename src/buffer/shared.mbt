///|
/// Invalid ranges and underflows leave the cursor or buffer untouched.
/// Underflow records (requested, available), capacity errors (length, extra).
#derive(Eq, @debug.Debug)
pub suberror BufferError {
  InvalidRange(String)
  Underflow(Int32, Int32)
  CapacityOverflow(Int32, Int32)
  InvalidUtf8
}

///|
/// An immutable range. Slicing retains the backing allocation. Use `to_bytes`
/// to release an oversized backing after keeping a small part of it.
///
/// ```mbt check
/// test {
///   let input = @buffer.SharedBytes::from_bytes(b"GET /index")
///   let fields = input.split_at(3)
///   assert_eq(fields.prefix().to_bytes(), b"GET")
///   assert_eq(fields.suffix().slice(1, 7).to_bytes(), b"/index")
/// }
/// ```
#valtype
struct SharedBytes {
  bytes : BytesView
}

///|
pub fn SharedBytes::new() -> SharedBytes {
  { bytes: b""[:], }
}

///|
/// Retains immutable Core bytes, including the original offset.
pub fn SharedBytes::from_bytes(bytes : BytesView) -> SharedBytes {
  { bytes, }
}

///|
/// Make an independent snapshot of borrowed input, even for a full view.
pub fn SharedBytes::copy_from_bytes(src : BytesView) -> SharedBytes {
  SharedBytes::from_bytes(src.to_fixedarray().unsafe_reinterpret_as_bytes())
}

///|
/// Copies mutable input exactly once.
pub fn SharedBytes::from_array(src : ArrayView[Byte]) -> SharedBytes {
  SharedBytes::from_bytes(Bytes::from_array(src))
}

///|
pub fn SharedBytes::from_fixed_array(
  src : FixedArray[Byte],
  start : Int32,
  end : Int32,
) -> SharedBytes raise BufferError {
  guard src.get_view(start~, end~) is Some(range) else {
    raise InvalidRange("fixed array")
  }
  SharedBytes::from_array(range)
}

///|
/// Transfers storage without copying. The caller must give up all mutable
/// access to the entire array, including bytes outside the returned range.
pub fn SharedBytes::unsafe_adopt_fixed_array(
  src : FixedArray[Byte],
  start : Int32,
  end : Int32,
) -> SharedBytes raise BufferError {
  SharedBytes::from_bytes(src.unsafe_reinterpret_as_bytes()).slice(start, end)
}

///|
pub fn SharedBytes::clone(self : SharedBytes) -> SharedBytes {
  self
}

///|
pub fn SharedBytes::len(self : SharedBytes) -> Int32 {
  self.bytes.length()
}

///|
pub fn SharedBytes::is_empty(self : SharedBytes) -> Bool {
  self.bytes.is_empty()
}

///|
pub fn SharedBytes::as_bytes_view(self : SharedBytes) -> BytesView {
  self.bytes
}

///|
/// This is the inverse representation cast used by Core's blit_from_bytes.
/// Only expose a read-only ArrayView. The array must never be written to.
#owned(bytes)
fn readonly_storage(bytes : Bytes) -> FixedArray[Byte] = "%identity"

///|
pub fn SharedBytes::view(self : SharedBytes) -> ArrayView[Byte] {
  let start = self.bytes.start_offset()
  readonly_storage(self.bytes.data()).exact_view(start~, end=start + self.len())
}

///|
pub fn SharedBytes::to_array(self : SharedBytes) -> Array[Byte] {
  self.bytes.to_array()
}

///|
pub fn SharedBytes::to_bytes(self : SharedBytes) -> Bytes {
  self.bytes.to_owned()
}

///|
/// Select the half-open range [start, end). Out-of-bounds indices are errors.
#inline
pub fn SharedBytes::slice(
  self : SharedBytes,
  start : Int32,
  end : Int32,
) -> SharedBytes raise BufferError {
  guard start >= 0 && start <= end && end <= self.len() else {
    raise InvalidRange("slice")
  }
  { bytes: self.bytes[start:end], }
}

///|
pub fn SharedBytes::prefix(
  self : SharedBytes,
  len : Int32,
) -> SharedBytes raise BufferError {
  self.slice(0, len)
}

///|
pub fn SharedBytes::suffix(
  self : SharedBytes,
  start : Int32,
) -> SharedBytes raise BufferError {
  self.slice(start, self.len())
}

///|
/// Join adjacent views of the same allocation without copying.
pub fn SharedBytes::try_join(
  self : SharedBytes,
  next : SharedBytes,
) -> SharedBytes? {
  if self.is_empty() {
    return Some(next)
  }
  if next.is_empty() {
    return Some(self)
  }
  let start = self.bytes.start_offset()
  let offset = next.bytes.start_offset()
  guard next.follows(self.bytes.data(), start + self.len()) else { return None }
  Some(SharedBytes::from_bytes(self.bytes.data()[start:offset + next.len()]))
}

///|
fn SharedBytes::follows(
  self : SharedBytes,
  backing : Bytes,
  end : Int32,
) -> Bool {
  self.bytes.start_offset() == end && physical_equal(backing, self.bytes.data())
}

///|
#valtype
struct SharedBytesSplit {
  source : SharedBytes
  at : Int32
}

///|
/// Describes a split without allocating a pair on the native target.
pub fn SharedBytes::split_at(
  self : SharedBytes,
  at : Int32,
) -> SharedBytesSplit raise BufferError {
  guard at >= 0 && at <= self.len() else { raise InvalidRange("split") }
  { source: self, at, }
}

///|
pub fn SharedBytesSplit::prefix(self : SharedBytesSplit) -> SharedBytes {
  { bytes: self.source.bytes[:self.at], }
}

///|
pub fn SharedBytesSplit::suffix(self : SharedBytesSplit) -> SharedBytes {
  { bytes: self.source.bytes[self.at:], }
}

///|
pub fn SharedBytesSplit::into_parts(
  self : SharedBytesSplit,
) -> (SharedBytes, SharedBytes) {
  (self.prefix(), self.suffix())
}

///|
pub impl Eq for SharedBytes with fn equal(self, other) {
  self.bytes == other.bytes
}

///|
pub impl Compare for SharedBytes with fn compare(self, other) {
  self.bytes.lexical_compare(other.bytes).compare(0)
}

///|
pub impl Hash for SharedBytes with fn hash_combine(self, hasher) {
  hasher.combine(self.bytes)
}

///|
pub impl @debug.Debug for SharedBytes with fn to_repr(self) {
  @debug.Repr::opaque_("SharedBytes", debug_bytes(self.view()))
}

///|
fn debug_bytes(bytes : ArrayView[Byte]) -> @debug.Repr {
  @debug.Repr::array(bytes.map(b => Repr(b)))
}
