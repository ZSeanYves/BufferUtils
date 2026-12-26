///|
/// Adapt any in-memory Buf as a fallible stream.
struct BufReaderAdapter[B](B)

///|
pub fn[B] BufReaderAdapter::new(source : B) -> BufReaderAdapter[B] {
  BufReaderAdapter(source)
}

///|
#alias(into_inner)
pub fn[B] BufReaderAdapter::get_ref(self : BufReaderAdapter[B]) -> B {
  self.0
}

///|
pub impl[B : @buffer.Buf] Read for BufReaderAdapter[B] with fn read(
  self,
  dst,
  offset,
  len,
) {
  check_range(dst.length(), offset, len, "BufReaderAdapter.read")
  checked_count(
    self.0.copy_to(dst.mut_view(start=offset, end=offset + len)),
    len,
    "BufReaderAdapter.read",
  )
}

///|
pub impl[B : @buffer.Buf] Read for BufReaderAdapter[B] with fn try_read_shared(
  self,
  len,
) {
  guard len >= 0 else {
    raise io_error(InvalidInput, "BufReaderAdapter.try_read_shared")
  }
  let head = self.0.chunk()
  let n = head.len().min(len)
  BufRead::consume(self, n)
  Some(try! head.prefix(n))
}

///|
pub impl[B : @buffer.Buf] BufRead for BufReaderAdapter[B] with fn fill_buf(self) {
  self.0.chunk().view()
}

///|
pub impl[B : @buffer.Buf] BufRead for BufReaderAdapter[B] with fn consume(
  self,
  n,
) {
  self.0.advance(n) catch {
    _ => raise io_error(InvalidInput, "consume")
  }
}

///|
/// Bounded sinks reject oversized writes atomically.
struct BufMutWriterAdapter[B](B)

///|
pub fn[B] BufMutWriterAdapter::new(sink : B) -> BufMutWriterAdapter[B] {
  BufMutWriterAdapter(sink)
}

///|
#alias(into_inner)
pub fn[B] BufMutWriterAdapter::get_ref(self : BufMutWriterAdapter[B]) -> B {
  self.0
}

///|
pub fn[B : @buffer.BufMut] BufMutWriterAdapter::into_shared_bytes(
  self : BufMutWriterAdapter[B],
) -> @buffer.SharedBytes {
  self.0.freeze()
}

///|
pub impl[B : @buffer.BufMut] Write for BufMutWriterAdapter[B] with fn write(
  self,
  src,
  offset,
  len,
) {
  check_range(src.length(), offset, len, "BufMutWriterAdapter.write")
  self.0.put_bytes_view(src[offset:offset + len]) catch {
    _ => raise io_error(WriteZero, "BufMutWriterAdapter.write")
  }
  len
}

///|
pub impl[B : @buffer.BufMut] Write for BufMutWriterAdapter[B] with fn write_shared(
  self,
  src,
) {
  self.0.put_bytes(src) catch {
    _ => raise io_error(WriteZero, "BufMutWriterAdapter.write_shared")
  }
  src.len()
}

///|
pub impl[B : @buffer.BufMut] Write for BufMutWriterAdapter[B] with fn flush(_) {
  ()
}

///|
/// Buffered halves with independent positions, for duplex transports.
struct BufStream[R, W] {
  input : BufReader[R]
  output : BufWriter[W]
}

///|
pub fn[R, W] BufStream::new(
  input : R,
  output : W,
  capacity~ : Int32 = DEFAULT_CAPACITY,
) -> BufStream[R, W] raise IoError {
  {
    input: BufReader::new(input, capacity~),
    output: BufWriter::new(output, capacity~),
  }
}

///|
pub fn[R, W] BufStream::into_parts(
  self : BufStream[R, W],
) -> (BufReader[R], BufWriter[W]) {
  (self.input, self.output)
}

///|
pub impl[R : Read, W] Read for BufStream[R, W] with fn read(
  self,
  dst,
  offset,
  len,
) {
  Read::read(self.input, dst, offset, len)
}

///|
pub impl[R : Read, W] BufRead for BufStream[R, W] with fn fill_buf(self) {
  BufRead::fill_buf(self.input)
}

///|
pub impl[R : Read, W] BufRead for BufStream[R, W] with fn consume(self, n) {
  BufRead::consume(self.input, n)
}

///|
pub impl[R, W : Write] Write for BufStream[R, W] with fn write(
  self,
  src,
  offset,
  len,
) {
  Write::write(self.output, src, offset, len)
}

///|
pub impl[R, W : Write] Write for BufStream[R, W] with fn flush(self) {
  Write::flush(self.output)
}
