///|
/// Mutable shared storage. Mutating a value whose storage is shared detaches
/// the current range before writing, preserving all immutable siblings.
pub struct BytesMut {
  mut storage : SharedStorage
  mut start : Int32
  mut end : Int32
  max_capacity : Int32
}

///|
pub fn BytesMut::new(
  capacity~ : Int32 = 0,
  max_capacity~ : Int32 = 2147483647,
) -> BytesMut raise BufferError {
  if capacity < 0 || max_capacity < 0 || capacity > max_capacity {
    raise BufferError::InvalidRange("invalid buffer capacity")
  }
  {
    storage: {
      data: FixedArray::make(capacity, (0).to_byte()),
      immutable: false,
    },
    start: 0,
    end: 0,
    max_capacity,
  }
}

///|
/// Create a buffer containing `length` initialized zero bytes.
pub fn BytesMut::zeroed(
  length : Int32,
  max_capacity~ : Int32 = 2147483647,
) -> BytesMut raise BufferError {
  let result = BytesMut::new(capacity=length, max_capacity~)
  result.end = length
  result
}

///|
/// Create a mutable buffer from an initialized byte view by copying it.
pub fn BytesMut::from_array(
  data : ArrayView[Byte],
  max_capacity~ : Int32 = 2147483647,
) -> BytesMut raise BufferError {
  let result = BytesMut::new(capacity=data.length(), max_capacity~)
  result.put_slice(data)
  result
}

///|
/// Return the number of initialized bytes.
pub fn BytesMut::len(self : BytesMut) -> Int32 {
  self.end - self.start
}

///|
/// Test whether no initialized bytes remain.
pub fn BytesMut::is_empty(self : BytesMut) -> Bool {
  self.len() == 0
}

///|
pub fn BytesMut::capacity(self : BytesMut) -> Int32 {
  self.storage.data.length() - self.start
}

///|
pub fn BytesMut::remaining_mut(self : BytesMut) -> Int32 {
  self.max_capacity - self.len()
}

///|
pub fn BytesMut::has_remaining_mut(self : BytesMut) -> Bool {
  self.remaining_mut() > 0
}

///|
pub fn BytesMut::view(self : BytesMut) -> ArrayView[Byte] {
  self.storage.data.exact_view(start=self.start, end=self.end)
}

///|
fn BytesMut::ensure_unique(self : BytesMut) -> Unit {
  if self.storage.immutable {
    self.detach_to(self.capacity())
  }
}

///|
/// Detach the visible range into one fresh mutable backing.
fn BytesMut::detach_to(self : BytesMut, capacity : Int32) -> Unit {
  let length = self.len()
  self.storage = self.storage.copy_range(self.start, self.end, capacity)
  self.start = 0
  self.end = length
}

///|
pub fn BytesMut::reserve(
  self : BytesMut,
  additional : Int32,
) -> Unit raise BufferError {
  if additional < 0 || additional > self.remaining_mut() {
    raise BufferError::CapacityOverflow(self.len(), additional)
  }
  let required_len = self.len() + additional
  if !self.storage.immutable &&
    additional <= self.storage.data.length() - self.end {
    return
  }
  let current = self.capacity()
  let doubled = if current > 1073741823 {
    2147483647
  } else {
    Int32::max(1, current * 2)
  }
  let target = if self.storage.immutable && required_len <= current {
    current
  } else {
    Int32::min(self.max_capacity, Int32::max(required_len, doubled))
  }
  self.detach_to(target)
}

///|
pub fn BytesMut::clear(self : BytesMut) -> Unit {
  self.start = 0
  self.end = 0
}

///|
pub fn BytesMut::truncate(
  self : BytesMut,
  length : Int32,
) -> Unit raise BufferError {
  if length < 0 || length > self.len() {
    raise BufferError::InvalidRange("truncate length is outside the buffer")
  }
  self.end = self.start + length
}

///|
/// Resize the initialized range, zero-filling newly initialized bytes.
pub fn BytesMut::resize(
  self : BytesMut,
  length : Int32,
  value~ : Byte = (0).to_byte(),
) -> Unit raise BufferError {
  if length < 0 {
    raise BufferError::InvalidRange("resize length must be non-negative")
  }
  if length <= self.len() {
    self.truncate(length)
    return
  }
  let additional = length - self.len()
  self.reserve(additional)
  self.storage.data.fill(value, start=self.end, end=self.end + additional)
  self.end += additional
}

///|
/// Append a copy of an initialized sub-range of this buffer.
pub fn BytesMut::extend_from_within(
  self : BytesMut,
  start : Int32,
  end : Int32,
) -> Unit raise BufferError {
  let original_len = self.len()
  if start < 0 || end < start || end > original_len {
    raise BufferError::InvalidRange("source range is outside the buffer")
  }
  let count = end - start
  self.reserve(count)
  let source_start = self.start + start
  self.storage.data.blit_to(
    self.storage.data,
    src_offset=source_start,
    dst_offset=self.end,
    len=count,
  )
  self.end += count
}

///|
pub fn BytesMut::put_byte(
  self : BytesMut,
  value : Byte,
) -> Unit raise BufferError {
  self.reserve(1)
  self.storage.data[self.end] = value
  self.end += 1
}

///|
pub fn BytesMut::put_slice(
  self : BytesMut,
  source : ArrayView[Byte],
) -> Unit raise BufferError {
  self.reserve(source.length())
  for i, byte in source {
    self.storage.data[self.end + i] = byte
  }
  self.end += source.length()
}

///|
/// Append a Core `BytesView` without allocating an intermediate array.
pub fn BytesMut::put_bytes_view(
  self : BytesMut,
  source : BytesView,
) -> Unit raise BufferError {
  self.reserve(source.length())
  self.storage.data.blit_from_bytesview(self.end, source)
  self.end += source.length()
}

///|
pub fn BytesMut::put_bytes(
  self : BytesMut,
  source : SharedBytes,
) -> Unit raise BufferError {
  if source.is_empty() {
    return
  }
  // Adopt a first immutable range, or extend it with an adjacent range.
  // The next independent mutation detaches through the existing COW path.
  if self.capacity() == 0 && source.storage.data.length() <= self.max_capacity {
    self.storage = source.storage
    self.start = source.start
    self.end = source.end
    return
  }
  if self.storage.immutable &&
    self.end == source.start &&
    physical_equal(self.storage.data, source.storage.data) &&
    source.len() <= self.remaining_mut() {
    self.end = source.end
    return
  }
  self.put_bytes_view(source.as_bytes_view())
}

///|
pub fn BytesMut::put_u16_be(
  self : BytesMut,
  value : UInt16,
) -> Unit raise BufferError {
  self.reserve(2)
  let position = self.end
  self.storage.data[position] = (value.to_int() >> 8).to_byte()
  self.storage.data[position + 1] = value.to_byte()
  self.end = position + 2
}

///|
pub fn BytesMut::put_i8(
  self : BytesMut,
  value : Int32,
) -> Unit raise BufferError {
  if value < -128 || value > 127 {
    raise BufferError::InvalidRange("i8 value is outside [-128, 127]")
  }
  self.reserve(1)
  self.storage.data[self.end] = (value & 0xFF).to_byte()
  self.end += 1
}

///|
pub fn BytesMut::put_u16_le(
  self : BytesMut,
  value : UInt16,
) -> Unit raise BufferError {
  self.reserve(2)
  let position = self.end
  self.storage.data[position] = value.to_byte()
  self.storage.data[position + 1] = (value.to_int() >> 8).to_byte()
  self.end = position + 2
}

///|
pub fn BytesMut::put_u32_be(
  self : BytesMut,
  value : UInt32,
) -> Unit raise BufferError {
  self.reserve(4)
  let position = self.end
  self.storage.data[position] = (value >> 24).to_byte()
  self.storage.data[position + 1] = (value >> 16).to_byte()
  self.storage.data[position + 2] = (value >> 8).to_byte()
  self.storage.data[position + 3] = value.to_byte()
  self.end = position + 4
}

///|
pub fn BytesMut::put_u32_le(
  self : BytesMut,
  value : UInt32,
) -> Unit raise BufferError {
  self.reserve(4)
  let position = self.end
  self.storage.data[position] = value.to_byte()
  self.storage.data[position + 1] = (value >> 8).to_byte()
  self.storage.data[position + 2] = (value >> 16).to_byte()
  self.storage.data[position + 3] = (value >> 24).to_byte()
  self.end = position + 4
}

///|
pub fn BytesMut::put_u64_be(
  self : BytesMut,
  value : UInt64,
) -> Unit raise BufferError {
  self.reserve(8)
  let position = self.end
  self.storage.data[position] = (value >> 56).to_byte()
  self.storage.data[position + 1] = (value >> 48).to_byte()
  self.storage.data[position + 2] = (value >> 40).to_byte()
  self.storage.data[position + 3] = (value >> 32).to_byte()
  self.storage.data[position + 4] = (value >> 24).to_byte()
  self.storage.data[position + 5] = (value >> 16).to_byte()
  self.storage.data[position + 6] = (value >> 8).to_byte()
  self.storage.data[position + 7] = value.to_byte()
  self.end = position + 8
}

///|
pub fn BytesMut::put_u64_le(
  self : BytesMut,
  value : UInt64,
) -> Unit raise BufferError {
  self.reserve(8)
  let position = self.end
  self.storage.data[position] = value.to_byte()
  self.storage.data[position + 1] = (value >> 8).to_byte()
  self.storage.data[position + 2] = (value >> 16).to_byte()
  self.storage.data[position + 3] = (value >> 24).to_byte()
  self.storage.data[position + 4] = (value >> 32).to_byte()
  self.storage.data[position + 5] = (value >> 40).to_byte()
  self.storage.data[position + 6] = (value >> 48).to_byte()
  self.storage.data[position + 7] = (value >> 56).to_byte()
  self.end = position + 8
}

///|
pub fn BytesMut::put_i16_be(
  self : BytesMut,
  value : Int16,
) -> Unit raise BufferError {
  self.put_u16_be(value.reinterpret_as_uint16())
}

///|
pub fn BytesMut::put_i16_le(
  self : BytesMut,
  value : Int16,
) -> Unit raise BufferError {
  self.put_u16_le(value.reinterpret_as_uint16())
}

///|
pub fn BytesMut::put_i32_be(
  self : BytesMut,
  value : Int32,
) -> Unit raise BufferError {
  self.put_u32_be(value.reinterpret_as_uint())
}

///|
pub fn BytesMut::put_i32_le(
  self : BytesMut,
  value : Int32,
) -> Unit raise BufferError {
  self.put_u32_le(value.reinterpret_as_uint())
}

///|
pub fn BytesMut::put_i64_be(
  self : BytesMut,
  value : Int64,
) -> Unit raise BufferError {
  self.put_u64_be(value.reinterpret_as_uint64())
}

///|
pub fn BytesMut::put_i64_le(
  self : BytesMut,
  value : Int64,
) -> Unit raise BufferError {
  self.put_u64_le(value.reinterpret_as_uint64())
}

///|
pub fn BytesMut::put_f32_be(
  self : BytesMut,
  value : Float,
) -> Unit raise BufferError {
  self.put_u32_be(value.reinterpret_as_uint())
}

///|
pub fn BytesMut::put_f32_le(
  self : BytesMut,
  value : Float,
) -> Unit raise BufferError {
  self.put_u32_le(value.reinterpret_as_uint())
}

///|
pub fn BytesMut::put_f64_be(
  self : BytesMut,
  value : Double,
) -> Unit raise BufferError {
  self.put_u64_be(value.reinterpret_as_uint64())
}

///|
pub fn BytesMut::put_f64_le(
  self : BytesMut,
  value : Double,
) -> Unit raise BufferError {
  self.put_u64_le(value.reinterpret_as_uint64())
}

///|
pub fn BytesMut::put_utf8(
  self : BytesMut,
  text : StringView,
) -> Unit raise BufferError {
  let encoded = @utf8.encode(text)
  self.put_bytes_view(encoded)
}

///|
pub fn BytesMut::split_to(
  self : BytesMut,
  count : Int32,
) -> BytesMut raise BufferError {
  if count < 0 || count > self.len() {
    raise BufferError::Underflow(count, self.len())
  }
  self.storage.mark_shared()
  let result = {
    storage: self.storage,
    start: self.start,
    end: self.start + count,
    max_capacity: self.max_capacity,
  }
  self.start += count
  result
}

///|
pub fn BytesMut::split_off(
  self : BytesMut,
  at : Int32,
) -> BytesMut raise BufferError {
  if at < 0 || at > self.len() {
    raise BufferError::InvalidRange("split index is outside the buffer")
  }
  self.storage.mark_shared()
  let result = {
    storage: self.storage,
    start: self.start + at,
    end: self.end,
    max_capacity: self.max_capacity,
  }
  self.end = self.start + at
  result
}

///|
/// Split off the complete initialized range, leaving this buffer empty.
pub fn BytesMut::split(self : BytesMut) -> BytesMut raise BufferError {
  self.split_to(self.len())
}

///|
/// Reclaim unused prefix capacity without allocating when storage is unique.
pub fn BytesMut::try_reclaim(
  self : BytesMut,
  additional : Int32,
) -> Bool raise BufferError {
  if additional < 0 || additional > self.remaining_mut() {
    raise BufferError::CapacityOverflow(self.len(), additional)
  }
  if additional <= self.storage.data.length() - self.end {
    return true
  }
  if self.storage.immutable ||
    self.len() + additional > self.storage.data.length() {
    return false
  }
  let length = self.len()
  self.storage.data.blit_to(
    self.storage.data,
    src_offset=self.start,
    dst_offset=0,
    len=length,
  )
  self.start = 0
  self.end = length
  true
}

///|
/// Join adjacent ranges sharing the same allocation without copying.
pub fn BytesMut::try_unsplit(self : BytesMut, other : BytesMut) -> Bool {
  if !physical_equal(self.storage, other.storage) || self.end != other.start {
    return false
  }
  self.end = other.end
  self.storage.mark_shared()
  true
}

///|
/// Join another buffer, copying only when the ranges cannot be rejoined.
pub fn BytesMut::unsplit(
  self : BytesMut,
  other : BytesMut,
) -> Unit raise BufferError {
  if !self.try_unsplit(other) {
    self.put_bytes_view(
      other.storage.data.unsafe_reinterpret_as_bytes()[other.start:other.end],
    )
  }
}

///|
/// Freeze without copying. Future mutable writes detach through COW.
pub fn BytesMut::freeze(self : BytesMut) -> SharedBytes {
  self.storage.mark_shared()
  { storage: self.storage, start: self.start, end: self.end, }
}

///|
/// Edit a temporary copy of the initialized range. A view retained by the
/// callback cannot mutate future snapshots. Do not resize the buffer in `f`.
pub fn[T] BytesMut::with_writable(
  self : BytesMut,
  f : (MutArrayView[Byte]) -> T,
) -> T {
  let staged = FixedArray::from_array(self.view())
  let result = f(staged.mut_view())
  // The callback may itself have called freeze or split.
  self.ensure_unique()
  staged.blit_to(
    self.storage.data,
    dst_offset=self.start,
    len=Int32::min(staged.length(), self.len()),
  )
  result
}

///|
/// Stage writes separately and commit only the prefix initialized by `f`.
pub fn[T] BytesMut::with_spare_capacity(
  self : BytesMut,
  minimum : Int32,
  f : (MutArrayView[Byte]) -> (Int32, T),
) -> T raise BufferError {
  self.reserve(minimum)
  let spare = FixedArray::make(self.storage.data.length() - self.end, b'\x00')
  let (initialized, result) = f(spare.mut_view())
  if initialized < 0 || initialized > spare.length() {
    raise BufferError::InvalidRange("initialized spare length is invalid")
  }
  self.put_bytes_view(spare.unsafe_reinterpret_as_bytes()[:initialized])
  result
}

///|
pub impl Eq for BytesMut with fn equal(self, other) {
  self.storage.data.unsafe_reinterpret_as_bytes()[self.start:self.end].equal(
    other.storage.data.unsafe_reinterpret_as_bytes()[other.start:other.end],
  )
}

///|
pub impl @debug.Debug for BytesMut with fn to_repr(self) {
  @debug.Repr::opaque_(
    "BytesMut",
    @debug.Repr::array(self.view().map(byte => Repr(byte))),
  )
}
