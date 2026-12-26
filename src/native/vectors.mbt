///|
/// The C stubs have 64 descriptor slots and return an Int32 byte count.
/// Empty slices must not turn a non-empty request into an apparent EOF.
fn[S, T] native_vectors(
  slices : ArrayView[S],
  empty : T,
  unpack : (S) -> (T, Int32, Int32),
) -> (FixedArray[T], FixedArray[Int32], FixedArray[Int32], Int32) {
  let capacity = Int32::min(slices.length(), 64)
  let buffers = FixedArray::make(capacity, empty)
  let offsets = FixedArray::make(capacity, 0)
  let lengths = FixedArray::make(capacity, 0)
  let mut count = 0
  let mut remaining = 2147483647
  for slice in slices {
    let (data, offset, len) = unpack(slice)
    if len == 0 {
      continue
    }
    buffers[count] = data
    offsets[count] = offset
    lengths[count] = Int32::min(remaining, len)
    remaining -= lengths[count]
    count += 1
    if count == capacity || remaining == 0 {
      break
    }
  }
  (buffers, offsets, lengths, count)
}

///|
fn read_vectors(
  slices : ArrayView[@io.IoSliceMut],
) -> (FixedArray[FixedArray[Byte]], FixedArray[Int32], FixedArray[Int32], Int32) {
  native_vectors(slices, FixedArray::make(0, b'\x00'), s => {
    (s.data(), s.offset(), s.len())
  })
}

///|
fn write_vectors(
  slices : ArrayView[@io.IoSlice],
) -> (FixedArray[Bytes], FixedArray[Int32], FixedArray[Int32], Int32) {
  native_vectors(slices, b"", s => (s.data(), s.offset(), s.len()))
}
