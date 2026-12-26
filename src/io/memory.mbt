///|
/// A seekable reader of a fixed immutable range. max_chunk bounds individual
/// reads. Taking the entire remainder is an ownership transfer.
struct MemoryReader {
  input : @buffer.SharedBytes
  mut pos : Int32
  max_chunk : Int32
}

///|
pub fn MemoryReader::new(
  bytes : Bytes,
  max_chunk~ : Int32 = 0x7fffffff,
) -> MemoryReader raise IoError {
  MemoryReader::from_shared(@buffer.SharedBytes::from_bytes(bytes), max_chunk~)
}

///|
pub fn MemoryReader::from_shared(
  input : @buffer.SharedBytes,
  max_chunk~ : Int32 = 0x7fffffff,
) -> MemoryReader raise IoError {
  guard max_chunk > 0 else { raise io_error(InvalidInput, "MemoryReader") }
  { input, pos: 0, max_chunk, }
}

///|
pub fn MemoryReader::remaining(self : MemoryReader) -> Int32 {
  self.input.len() - self.pos
}

///|
fn MemoryReader::take(self : MemoryReader, n : Int32) -> @buffer.SharedBytes {
  let start = self.pos
  self.pos += n
  try! self.input.slice(start, self.pos)
}

///|
pub impl Read for MemoryReader with fn read(self, dst, offset, len) {
  check_range(dst.length(), offset, len, "MemoryReader.read")
  let n = len.min(self.max_chunk).min(self.remaining())
  dst.blit_from_bytesview(offset, self.take(n).as_bytes_view())
  n
}

///|
pub impl Read for MemoryReader with fn try_read_shared(self, len) {
  guard len >= 0 else { raise io_error(InvalidInput, "try_read_shared") }
  Some(self.take(len.min(self.max_chunk).min(self.remaining())))
}

///|
pub impl Read for MemoryReader with fn take_remaining_shared(self) {
  Some(self.take(self.remaining()))
}

///|
pub impl BufRead for MemoryReader with fn fill_buf(self) {
  self.input.view()[self.pos:self.pos + self.remaining().min(self.max_chunk)]
}

///|
pub impl BufRead for MemoryReader with fn consume(self, n) {
  check_range(self.remaining().min(self.max_chunk), 0, n, "consume")
  self.pos += n
}

///|
pub impl Seek for MemoryReader with fn seek(self, from) {
  let end = self.input.len().to_int64()
  let pos = from.resolve(current=self.pos.to_int64(), end~)
  guard pos <= end else { raise io_error(InvalidInput, "MemoryReader.seek") }
  self.pos = pos.to_int()
  pos
}

///|
struct MemoryWriter {
  output : @buffer.BytesMut
  max_chunk : Int32
}

///|
pub fn MemoryWriter::new(
  max_chunk~ : Int32 = 0x7fffffff,
) -> MemoryWriter raise IoError {
  guard max_chunk > 0 else { raise io_error(InvalidInput, "MemoryWriter") }
  { output: try! @buffer.BytesMut::new(), max_chunk, }
}

///|
pub fn MemoryWriter::to_shared_bytes(
  self : MemoryWriter,
) -> @buffer.SharedBytes {
  self.output.freeze()
}

///|
pub fn MemoryWriter::to_bytes(self : MemoryWriter) -> Bytes {
  self.to_shared_bytes().to_bytes()
}

///|
pub impl Write for MemoryWriter with fn write(self, src, offset, len) {
  check_range(src.length(), offset, len, "MemoryWriter.write")
  let n = self.max_chunk.min(len)
  self.output.put_bytes_view(src[offset:offset + n]) catch {
    _ => raise io_error(OutOfMemory, "MemoryWriter.write")
  }
  n
}

///|
pub impl Write for MemoryWriter with fn write_shared(self, src) {
  let n = self.max_chunk.min(src.len())
  let part = if n == src.len() { src } else { try! src.prefix(n) }
  self.output.put_bytes(part) catch {
    _ => raise io_error(OutOfMemory, "write_shared")
  }
  n
}

///|
pub impl Write for MemoryWriter with fn flush(_) {
  ()
}
