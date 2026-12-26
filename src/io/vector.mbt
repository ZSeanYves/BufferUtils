///|
/// A checked scatter/gather source. Offsets are relative to the Core bytes.
#valtype
struct IoSlice {
  bytes : BytesView
}

///|
pub fn IoSlice::new(
  data : Bytes,
  offset : Int32,
  length : Int32,
) -> IoSlice raise IoError {
  check_range(data.length(), offset, length, "IoSlice")
  { bytes: data[offset:offset + length], }
}

///|
pub fn IoSlice::data(self : IoSlice) -> Bytes {
  self.bytes.data()
}

///|
pub fn IoSlice::offset(self : IoSlice) -> Int32 {
  self.bytes.start_offset()
}

///|
pub fn IoSlice::len(self : IoSlice) -> Int32 {
  self.bytes.length()
}

///|
pub fn IoSlice::is_empty(self : IoSlice) -> Bool {
  self.bytes.is_empty()
}

///|
/// A checked destination. Use disjoint ranges for a vectored read.
#valtype
struct IoSliceMut {
  backing : FixedArray[Byte]
  start : Int32
  size : Int32
}

///|
pub fn IoSliceMut::new(
  backing : FixedArray[Byte],
  start : Int32,
  size : Int32,
) -> IoSliceMut raise IoError {
  check_range(backing.length(), start, size, "IoSliceMut")
  { backing, start, size, }
}

///|
pub fn IoSliceMut::data(self : IoSliceMut) -> FixedArray[Byte] {
  self.backing
}

///|
pub fn IoSliceMut::offset(self : IoSliceMut) -> Int32 {
  self.start
}

///|
pub fn IoSliceMut::len(self : IoSliceMut) -> Int32 {
  self.size
}

///|
pub fn IoSliceMut::is_empty(self : IoSliceMut) -> Bool {
  self.size == 0
}

///|
pub fn[R : Read] read_exact_vectored(
  r : R,
  segments : ArrayView[MutArrayView[Byte]],
) -> Unit raise IoError {
  let mut total = 0L
  for segment in segments {
    r.read_exact(segment) catch {
      e => raise e.add_progress(total)
    }
    total += segment.length().to_int64()
  }
}

///|
pub fn[W : Write] write_all_vectored(
  w : W,
  segments : ArrayView[ArrayView[Byte]],
) -> Unit raise IoError {
  let mut total = 0L
  for segment in segments {
    w.write_all(segment) catch {
      e => raise e.add_progress(total)
    }
    total += segment.length().to_int64()
  }
}
