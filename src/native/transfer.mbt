///|
#borrow(h, dst)
extern "c" fn read_raw(
  h : Handle,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32 = "bu_read"

///|
#borrow(h, src)
extern "c" fn write_raw(
  h : Handle,
  src : Bytes,
  offset : Int32,
  len : Int32,
) -> Int32 = "bu_write"

///|
fn Handle::read(
  self : Handle,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
  path : String,
) -> Int32 raise @io.IoError {
  @io.check_range(dst.length(), offset, len, "read")
  count(read_raw(self, dst, offset, len), "read", path)
}

///|
fn Handle::write(
  self : Handle,
  src : Bytes,
  offset : Int32,
  len : Int32,
  path : String,
) -> Int32 raise @io.IoError {
  @io.check_range(src.length(), offset, len, "write")
  count(write_raw(self, src, offset, len), "write", path)
}

///|
#borrow(h)
extern "c" fn Handle::vector_limit(h : Handle) -> Int32 = "bu_vector_limit"

///|
#borrow(h, data, ranges)
extern "c" fn read_vector(
  h : Handle,
  data : FixedArray[FixedArray[Byte]],
  ranges : FixedArray[Int32],
  n : Int32,
) -> Int32 = "bu_read_vector"

///|
#borrow(h, data, ranges)
extern "c" fn write_vector(
  h : Handle,
  data : FixedArray[Bytes],
  ranges : FixedArray[Int32],
  n : Int32,
) -> Int32 = "bu_write_vector"

///|
/// IoSlice and IoSliceMut have checked ranges. Pass the backing references
/// separately from offsets so the C ABI never relies on their struct layout.
#locals(extract)
fn[S, B] gather(
  parts : ArrayView[S],
  limit : Int32,
  empty : B,
  extract : (S) -> (B, Int32, Int32),
) -> (FixedArray[B], FixedArray[Int32], Int32) {
  let size = limit.min(parts.length())
  let data = FixedArray::make(size, empty)
  let ranges = FixedArray::make(2 * size, 0)
  let mut n = 0
  let mut room = 0x7fffffff
  for part in parts {
    let (backing, start, len) = extract(part)
    if len == 0 {
      continue
    }
    data[n] = backing
    ranges[2 * n] = start
    let used = room.min(len)
    ranges[2 * n + 1] = used
    room -= used
    n += 1
    if n == size || room == 0 {
      break
    }
  }
  (data, ranges, n)
}

///|
fn Handle::readv(
  self : Handle,
  dst : ArrayView[@io.IoSliceMut],
  path : String,
) -> Int32 raise @io.IoError {
  let (data, ranges, n) = gather(
    dst,
    self.vector_limit(),
    FixedArray::make(0, b'\x00'),
    p => (p.data(), p.offset(), p.len()),
  )
  count(read_vector(self, data, ranges, n), "read_vectored", path)
}

///|
fn Handle::writev(
  self : Handle,
  src : ArrayView[@io.IoSlice],
  path : String,
) -> Int32 raise @io.IoError {
  let (data, ranges, n) = gather(src, self.vector_limit(), b"", p => {
    (p.data(), p.offset(), p.len())
  })
  count(write_vector(self, data, ranges, n), "write_vectored", path)
}

///|
pub impl @io.Read for NativeFile with fn read(self, dst, offset, len) {
  self.reader().read(dst, offset, len, self.path)
}

///|
pub impl @io.Write for NativeFile with fn write(self, src, offset, len) {
  self.writer().write(src, offset, len, self.path)
}

///|
pub impl @io.Read for NativeFile with fn is_read_vectored(self) {
  self.handle.vector_limit() > 1
}

///|
pub impl @io.Write for NativeFile with fn is_write_vectored(self) {
  self.handle.vector_limit() > 1
}

///|
pub impl @io.Read for NativeFile with fn read_vectored(self, dst) {
  self.reader().readv(dst, self.path)
}

///|
pub impl @io.Write for NativeFile with fn write_vectored(self, src) {
  self.writer().writev(src, self.path)
}
