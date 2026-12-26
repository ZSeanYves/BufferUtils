///|
/// Only an Exclusive allocation may be written. When a range escapes we
/// replace it with Core bytes. Even a caller retaining BytesView::data()
/// cannot observe subsequent updates to the tail.
priv enum Storage {
  Exclusive(FixedArray[Byte])
  // Preserve reserved space after freezing our own allocation. A range
  // imported from an arbitrary parent brings no reservation with it.
  Shared(Bytes, reserved_end~ : Int32)
}

///|
/// A growable, bounded byte buffer. Snapshots and splits are constant time.
/// The first write to shared storage copies just the visible bytes.
///
/// ```mbt check
/// test {
///   let packet = @buffer.BytesMut::new(max_capacity=32)
///   packet.put_u16_be(3U.to_uint16())
///   packet.put_utf8("abc")
///   let saved = packet.freeze()
///   packet.clear()
///   packet.put_byte(b'x')
///   let input = saved.cursor()
///   assert_eq(input.get_utf8(input.get_u16_be().to_int()), "abc")
/// }
/// ```
struct BytesMut {
  mut storage : Storage
  mut start : Int32
  mut end : Int32
  limit : Int32
}

///|
pub fn BytesMut::new(
  capacity~ : Int32 = 0,
  max_capacity~ : Int32 = 0x7fffffff,
) -> BytesMut raise BufferError {
  guard capacity >= 0 && capacity <= max_capacity else {
    raise InvalidRange("capacity")
  }
  {
    storage: Exclusive(FixedArray::make(capacity, b'\x00')),
    start: 0,
    end: 0,
    limit: max_capacity,
  }
}

///|
pub fn BytesMut::zeroed(
  len : Int32,
  max_capacity~ : Int32 = 0x7fffffff,
) -> BytesMut raise BufferError {
  let b = BytesMut::new(capacity=len, max_capacity~)
  b.end = len
  b
}

///|
pub fn BytesMut::from_array(
  src : ArrayView[Byte],
  max_capacity~ : Int32 = 0x7fffffff,
) -> BytesMut raise BufferError {
  guard src.length() <= max_capacity else { raise InvalidRange("capacity") }
  {
    storage: Exclusive(FixedArray::from_array(src)),
    start: 0,
    end: src.length(),
    limit: max_capacity,
  }
}

///|
/// Start an editable buffer with an immutable range. The source stays valid.
pub fn SharedBytes::to_mut(self : SharedBytes) -> BytesMut {
  BytesMut::from_range(self.bytes, 0x7fffffff)
}

///|
fn BytesMut::from_range(view : BytesView, limit : Int32) -> BytesMut {
  let start = view.start_offset()
  {
    storage: Shared(view.data(), reserved_end=0),
    start,
    end: start + view.length(),
    limit,
  }
}

///|
pub fn BytesMut::len(self : BytesMut) -> Int32 {
  self.end - self.start
}

///|
pub fn BytesMut::is_empty(self : BytesMut) -> Bool {
  self.start == self.end
}

///|
/// Bytes addressable from the current start before growing the backing.
/// Shared storage may still need a copy.
pub fn BytesMut::capacity(self : BytesMut) -> Int32 {
  match self.storage {
    Exclusive(data) => data.length() - self.start
    Shared(_, reserved_end~) => self.end.max(reserved_end) - self.start
  }
}

///|
pub impl BufMut for BytesMut with fn remaining_mut(self) {
  self.limit - self.len()
}

///|
/// Borrowed until the next mutation. Use `freeze` for a persistent snapshot.
pub fn BytesMut::view(self : BytesMut) -> ArrayView[Byte] {
  match self.storage {
    Exclusive(data) => data[self.start:self.end]
    Shared(bytes, ..) =>
      SharedBytes::from_bytes(bytes[self.start:self.end]).view()
  }
}

///|
pub impl BufMut for BytesMut with fn freeze(self) {
  if self.is_empty() {
    return SharedBytes::new()
  }
  let bytes = match self.storage {
    Shared(bytes, ..) => bytes
    Exclusive(data) => {
      let bytes = data.unsafe_reinterpret_as_bytes()
      self.storage = Shared(bytes, reserved_end=bytes.length())
      bytes
    }
  }
  { bytes: bytes[self.start:self.end], }
}

///|
fn BytesMut::check_growth(self : BytesMut, n : Int32) -> Unit raise BufferError {
  guard n >= 0 && n <= self.remaining_mut() else {
    raise CapacityOverflow(self.len(), n)
  }
}

///|
/// An exclusive allocation always fits the configured limit.
#inline
fn BytesMut::writable(
  self : BytesMut,
  extra : Int32,
) -> FixedArray[Byte] raise BufferError {
  if self.storage is Exclusive(data) &&
    extra >= 0 &&
    extra <= data.length() - self.end {
    data
  } else {
    self.make_room(extra)
  }
}

///|
fn BytesMut::compact(self : BytesMut, data : FixedArray[Byte]) -> Unit {
  let len = self.len()
  data.blit_to(data, src_offset=self.start, len~)
  self.start = 0
  self.end = len
}

///|
/// The only transition to writable storage. Cap growth before addition
/// so neither doubling nor a caller's size can overflow.
fn BytesMut::make_room(
  self : BytesMut,
  extra : Int32,
) -> FixedArray[Byte] raise BufferError {
  self.check_growth(extra)
  let current = self.capacity()
  let len = self.len()
  let needed = len + extra
  // Move at most as many bytes as were consumed. The new prefix cannot
  // overwrite the old range, even if put_slice borrows from that range.
  if self.storage is Exclusive(data) &&
    self.start >= len &&
    needed <= data.length() {
    self.compact(data)
    return data
  }
  let capacity = if needed <= current {
    current
  } else {
    let doubled = current + current.min(self.limit - current)
    needed.max(doubled.max(8).min(self.limit))
  }
  let data = FixedArray::make(capacity, b'\x00')
  data.mut_view().blit_from_array(self.view())
  self.storage = Exclusive(data)
  self.start = 0
  self.end = len
  data
}

///|
pub impl BufMut for BytesMut with fn reserve(self, n) {
  if n != 0 {
    ignore(self.writable(n))
  }
}

///|
/// Succeed only if the next append can fit without allocating.
pub fn BytesMut::try_reclaim(
  self : BytesMut,
  n : Int32,
) -> Bool raise BufferError {
  self.check_growth(n)
  if n == 0 {
    return true
  }
  guard self.storage is Exclusive(data) && n <= data.length() - self.len() else {
    return false
  }
  if n > data.length() - self.end {
    self.compact(data)
  }
  true
}

///|
pub fn BytesMut::clear(self : BytesMut) -> Unit {
  self.start = 0
  self.end = 0
}

///|
pub fn BytesMut::truncate(
  self : BytesMut,
  len : Int32,
) -> Unit raise BufferError {
  guard len >= 0 && len <= self.len() else { raise InvalidRange("truncate") }
  self.end = self.start + len
}

///|
pub fn BytesMut::resize(
  self : BytesMut,
  len : Int32,
  value~ : Byte = b'\x00',
) -> Unit raise BufferError {
  if len <= self.len() {
    return self.truncate(len)
  }
  let extra = len - self.len()
  let dst = self.writable(extra)
  dst.fill(value, start=self.end, end=self.end + extra)
  self.end += extra
}

///|
pub fn BytesMut::extend_from_within(
  self : BytesMut,
  start : Int32,
  end : Int32,
) -> Unit raise BufferError {
  guard self.view().get_view(start~, end~) is Some(src) else {
    raise InvalidRange("extend_from_within")
  }
  self.put_slice(src)
}

///|
/// The callback can retain its argument. Stage edits separately and recheck
/// ownership after the callback, which may have taken another snapshot.
pub fn[T] BytesMut::with_writable(
  self : BytesMut,
  edit : (MutArrayView[Byte]) -> T,
) -> T {
  let temp = FixedArray::from_array(self.view())
  let result = edit(temp.mut_view())
  let data = try! self.writable(0)
  temp.blit_to(data, dst_offset=self.start, len=self.len().min(temp.length()))
  result
}

///|
/// Commit only the initialized prefix. A failed count cannot expose staged data.
pub fn[T] BytesMut::with_spare_capacity(
  self : BytesMut,
  minimum : Int32,
  fill : (MutArrayView[Byte]) -> (Int32, T),
) -> T raise BufferError {
  self.check_growth(minimum)
  let temp = FixedArray::make(
    minimum.max(self.capacity() - self.len()),
    b'\x00',
  )
  let (count, result) = fill(temp.mut_view())
  guard count >= 0 && count <= temp.length() else {
    raise InvalidRange("initialized length")
  }
  self.put_slice(temp[:count])
  result
}

///|
pub impl Eq for BytesMut with fn equal(self, other) {
  self.view() == other.view()
}

///|
pub impl @debug.Debug for BytesMut with fn to_repr(self) {
  @debug.Repr::opaque_("BytesMut", debug_bytes(self.view()))
}
