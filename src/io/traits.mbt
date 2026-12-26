///|
/// A validated immutable byte range used by vectored writes.
#valtype
pub struct IoSlice {
  data : Bytes
  offset : Int32
  length : Int32
}

///|
pub fn IoSlice::new(
  data : Bytes,
  offset : Int32,
  length : Int32,
) -> IoSlice raise IoError {
  if offset < 0 || length < 0 || offset > data.length() - length {
    raise io_error(
      InvalidInput,
      "IoSlice::new",
      message="source range is invalid",
    )
  }
  { data, offset, length, }
}

///|
#inline
pub fn IoSlice::data(self : IoSlice) -> Bytes {
  self.data
}

///|
#inline
pub fn IoSlice::offset(self : IoSlice) -> Int32 {
  self.offset
}

///|
#inline
pub fn IoSlice::len(self : IoSlice) -> Int32 {
  self.length
}

///|
#inline
pub fn IoSlice::is_empty(self : IoSlice) -> Bool {
  self.length == 0
}

///|
/// A validated mutable fixed-array range used by vectored reads.
#valtype
pub struct IoSliceMut {
  data : FixedArray[Byte]
  offset : Int32
  length : Int32
}

///|
pub fn IoSliceMut::new(
  data : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> IoSliceMut raise IoError {
  if offset < 0 || length < 0 || offset > data.length() - length {
    raise io_error(
      InvalidInput,
      "IoSliceMut::new",
      message="destination range is invalid",
    )
  }
  { data, offset, length, }
}

///|
pub fn IoSliceMut::data(self : IoSliceMut) -> FixedArray[Byte] {
  self.data
}

///|
pub fn IoSliceMut::offset(self : IoSliceMut) -> Int32 {
  self.offset
}

///|
pub fn IoSliceMut::len(self : IoSliceMut) -> Int32 {
  self.length
}

///|
pub fn IoSliceMut::is_empty(self : IoSliceMut) -> Bool {
  self.length == 0
}

///|
/// A fallible source that reads into caller-owned storage.
/// A reader must not retain the destination after returning.
pub(open) trait Read {
  /// Read into a caller-owned fixed array range without an intermediate copy.
  fn read(Self, FixedArray[Byte], Int32, Int32) -> Int32 raise IoError
  /// Consume a known immutable remainder, or leave the stream untouched.
  fn take_remaining_shared(Self) -> @buffer.SharedBytes? raise IoError = _
  /// Explicit copying adapter for ordinary mutable arrays.
  fn read_array(Self, MutArrayView[Byte]) -> Int32 raise IoError = _
  fn read_fixed(Self, FixedArray[Byte], Int32, Int32) -> Int32 raise IoError = _
  fn read_vectored(Self, ArrayView[IoSliceMut]) -> Int32 raise IoError = _
  fn read_exact(Self, MutArrayView[Byte]) -> Unit raise IoError = _
  fn is_read_vectored(Self) -> Bool = _
}

///|
impl Read with fn take_remaining_shared(_self) {
  None
}

///|
/// The default fixed-array path preserves the slice-based `Read` contract.
impl Read with fn read_array(self, destination) {
  let fixed = FixedArray::make(destination.length(), (0).to_byte())
  let count = Read::read(self, fixed, 0, destination.length())
  validate_progress("read_array", count, destination.length())
  destination.blit_from_array(fixed[:count])
  count
}

///|
impl Read with fn read_fixed(self, destination, offset, length) {
  if offset < 0 || length < 0 || offset > destination.length() - length {
    raise io_error(
      InvalidInput,
      "read_fixed",
      message="destination range is invalid",
    )
  }
  let count = Read::read(self, destination, offset, length)
  validate_progress("read_fixed", count, length)
  count
}

///|
/// Default vectored read behavior uses the first non-empty destination.
impl Read with fn read_vectored(self, destinations) {
  for item in destinations {
    if !item.is_empty() {
      let count = Read::read(self, item.data(), item.offset(), item.len())
      validate_progress("read_vectored", count, item.len())
      return count
    }
  }
  0
}

///|
impl Read with fn is_read_vectored(_self) {
  false
}

///|
/// Read until the destination has been filled.
impl Read with fn read_exact(self, dst) {
  let mut completed = 0
  while completed < dst.length() {
    let count = Read::read_array(self, dst.mut_view(start=completed)) catch {
      error => {
        retry_interrupted(error, completed)
        continue
      }
    }
    validate_progress("read", count, dst.length() - completed)
    if count == 0 {
      raise io_error(
        UnexpectedEof,
        "read_exact",
        progress=completed.to_int64(),
        message="source reached EOF before filling the destination",
      )
    }
    completed += count
  }
}

///|
/// A fallible destination that may accept only part of an input view.
/// Copy any bytes that need to outlive the write.
pub(open) trait Write {
  /// Write a range of immutable Core Bytes without copying.
  fn write(Self, Bytes, Int32, Int32) -> Int32 raise IoError
  /// This immutable range may be retained by the destination.
  fn write_shared(Self, @buffer.SharedBytes) -> Int32 raise IoError = _
  /// Explicit copying adapter for ordinary arrays.
  fn write_array(Self, ArrayView[Byte]) -> Int32 raise IoError = _
  fn write_vectored(Self, ArrayView[IoSlice]) -> Int32 raise IoError = _
  fn flush(Self) -> Unit raise IoError
  fn write_all(Self, ArrayView[Byte]) -> Unit raise IoError = _
  fn is_write_vectored(Self) -> Bool = _
}

///|
impl Write with fn write_shared(self, source) {
  let bytes = source.as_bytes_view()
  self.write(bytes.data(), bytes.start_offset(), source.len())
}

///|
/// Default vectored write behavior uses the first non-empty source.
impl Write with fn write_vectored(self, sources) {
  for item in sources {
    if !item.is_empty() {
      let count = Write::write(self, item.data(), item.offset(), item.len())
      validate_progress("write_vectored", count, item.len())
      return count
    }
  }
  0
}

///|
impl Write with fn write_array(self, source) {
  let fixed = FixedArray::from_array(source)
  let bytes = fixed.unsafe_reinterpret_as_bytes()
  Write::write(self, bytes, 0, source.length())
}

///|
impl Write with fn is_write_vectored(_self) {
  false
}

///|
/// An explicitly closeable resource. Closing is idempotent by contract.
pub(open) trait Close {
  fn close(Self) -> Unit raise IoError
  fn is_closed(Self) -> Bool
}

///|
/// Write an entire byte view, retrying ordinary short writes.
impl Write with fn write_all(self, src) {
  let mut completed = 0
  while completed < src.length() {
    let count = Write::write_array(self, src[completed:]) catch {
      error => {
        retry_interrupted(error, completed)
        continue
      }
    }
    validate_progress("write", count, src.length() - completed)
    if count == 0 {
      raise io_error(
        WriteZero,
        "write_all",
        progress=completed.to_int64(),
        message="destination accepted zero bytes",
      )
    }
    completed += count
  }
}

///|
/// Fill every destination in order, preserving cumulative partial progress.
pub fn[R : Read] read_exact_vectored(
  reader : R,
  destinations : ArrayView[MutArrayView[Byte]],
) -> Unit raise IoError {
  let mut completed = 0L
  for destination in destinations {
    Read::read_exact(reader, destination) catch {
      error => raise error.add_progress(completed)
    }
    completed += destination.length().to_int64()
  }
}

///|
/// Fill a fixed-array range, preserving the zero-copy native destination.
pub fn[R : Read] read_exact_fixed(
  reader : R,
  destination : FixedArray[Byte],
  offset : Int32,
  length : Int32,
) -> Unit raise IoError {
  if offset < 0 || length < 0 || offset > destination.length() - length {
    raise io_error(
      InvalidInput,
      "read_exact_fixed",
      message="destination range is invalid",
    )
  }
  let mut completed = 0
  while completed < length {
    let count = Read::read(
      reader,
      destination,
      offset + completed,
      length - completed,
    ) catch {
      error => {
        retry_interrupted(error, completed)
        continue
      }
    }
    validate_progress("read_exact_fixed", count, length - completed)
    if count == 0 {
      raise io_error(
        UnexpectedEof,
        "read_exact_fixed",
        progress=completed.to_int64(),
      )
    }
    completed += count
  }
}

///|
/// Write every source in order, preserving cumulative partial progress.
#inline
pub fn[W : Write] write_all_vectored(
  writer : W,
  sources : ArrayView[ArrayView[Byte]],
) -> Unit raise IoError {
  let mut completed = 0L
  for source in sources {
    Write::write_all(writer, source) catch {
      error => raise error.add_progress(completed)
    }
    completed += source.length().to_int64()
  }
}

///|
/// Write a Core Bytes range, retrying short writes without copying.
#inline
pub fn[W : Write] write_all_bytes(
  writer : W,
  source : Bytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.length() - offset,
) -> Unit raise IoError {
  if offset < 0 || len < 0 || offset > source.length() - len {
    raise io_error(
      InvalidInput,
      "write_all_bytes",
      message="source range is invalid",
    )
  }
  write_range(writer, Core(source), offset, len)
}

///|
/// Write one range from immutable shared storage without materializing it.
pub fn[W : Write] write_shared(
  writer : W,
  source : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Int32 raise IoError {
  if offset < 0 || len < 0 || offset > source.len() - len {
    raise io_error(
      InvalidInput,
      "write_shared",
      message="source range is invalid",
    )
  }
  let count = Write::write_shared(writer, shared_range(source, offset, len))
  validate_progress("write_shared", count, len)
  count
}

///|
/// Write an entire immutable shared range, retrying short and interrupted
/// writes without materializing it.
pub fn[W : Write] write_all_shared(
  writer : W,
  source : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Unit raise IoError {
  if offset < 0 || len < 0 || offset > source.len() - len {
    raise io_error(
      InvalidInput,
      "write_all_shared",
      message="source range is invalid",
    )
  }
  write_range(writer, Shared(source), offset, len)
}

///|
fn shared_range(
  source : @buffer.SharedBytes,
  offset : Int32,
  len : Int32,
) -> @buffer.SharedBytes raise IoError {
  source.slice(offset, offset + len) catch {
    _ => raise io_error(InvalidInput, "shared range")
  }
}

///|
priv enum WriteSource {
  Core(Bytes)
  Shared(@buffer.SharedBytes)
}

///|
fn[W : Write] write_range(
  writer : W,
  source : WriteSource,
  start : Int32,
  len : Int32,
) -> Unit raise IoError {
  let operation = match source {
    Core(_) => "write_all_bytes"
    Shared(_) => "write_all_shared"
  }
  let mut completed = 0
  while completed < len {
    let count = try {
      match source {
        Core(bytes) =>
          Write::write(writer, bytes, start + completed, len - completed)
        Shared(bytes) =>
          Write::write_shared(
            writer,
            shared_range(bytes, start + completed, len - completed),
          )
      }
    } catch {
      error => {
        retry_interrupted(error, completed)
        continue
      }
    }
    validate_progress(operation, count, len - completed)
    if count == 0 {
      raise io_error(WriteZero, operation, progress=completed.to_int64())
    }
    completed += count
  }
}

///|
/// A reader that exposes its current buffer for allocation-free parsing.
pub(open) trait BufRead: Read {
  fn fill_buf(Self) -> ArrayView[Byte] raise IoError
  fn consume(Self, Int32) -> Unit raise IoError
  fn has_data_left(Self) -> Bool raise IoError = _
  fn read_until(Self, Byte, Array[Byte]) -> Int32 raise IoError = _
  fn skip_until(Self, Byte) -> Int32 raise IoError = _
  fn read_line(Self, StringBuilder) -> Int32 raise IoError = _
}

///|
impl BufRead with fn has_data_left(self) {
  !BufRead::fill_buf(self).is_empty()
}

///|
/// Seekable byte streams use a logical position independent of buffering.
#derive(Eq, @debug.Debug)
pub(all) enum SeekFrom {
  Start(Int64)
  Current(Int64)
  End(Int64)
}

///|
pub(open) trait Seek {
  fn seek(Self, SeekFrom) -> Int64 raise IoError
  fn stream_position(Self) -> Int64 raise IoError
  fn rewind(Self) -> Unit raise IoError = _
}

///|
impl Seek with fn rewind(self) {
  ignore(Seek::seek(self, Start(0L)))
}

///|
/// Read all remaining bytes and decode them as UTF-8.
pub fn[R : Read] read_to_string(reader : R) -> String raise IoError {
  let bytes : Array[Byte] = []
  ignore(read_to_end(reader, bytes))
  let core_bytes = FixedArray::from_array(bytes[:]).unsafe_reinterpret_as_bytes()
  @utf8.decode(core_bytes[:]) catch {
    _ =>
      raise io_error(
        InvalidData,
        "read_to_string",
        message="input is not UTF-8",
      )
  }
}

///|
/// Append with geometric capacity growth. Growing `ArrayView::blit_to`
/// directly reallocates to the exact new length on current Core releases.
fn append_bytes(dst : Array[Byte], src : ArrayView[Byte]) -> Unit raise IoError {
  if src.is_empty() {
    return
  }
  let start = dst.length()
  if src.length() > 2147483647 - start {
    raise io_error(InvalidInput, "append", message="byte array length overflow")
  }
  let required = start + src.length()
  if required > dst.capacity() {
    let doubled = if dst.capacity() > 1073741823 {
      2147483647
    } else {
      Int32::max(1, dst.capacity() * 2)
    }
    dst.reserve_capacity(Int32::max(required, doubled))
  }
  dst.resize(required, (0).to_byte())
  src.blit_to(dst, dst_offset=start)
}

///|
fn next_shared_capacity(
  current : Int32,
  progress : Int32,
) -> Int32 raise IoError {
  if current == 2147483647 {
    raise io_error(
      OutOfMemory,
      "read_to_shared_bytes",
      progress=progress.to_int64(),
      message="shared byte length exceeds the supported range",
    )
  }
  if current > 1073741823 {
    2147483647
  } else {
    current * 2
  }
}

///|
fn adopt_shared_storage(
  storage : FixedArray[Byte],
  start : Int32,
  end : Int32,
  progress : Int32,
) -> @buffer.SharedBytes raise IoError {
  @buffer.SharedBytes::unsafe_adopt_fixed_array(storage, start, end) catch {
    error =>
      raise io_error(
        ContractViolation,
        "read_to_shared_bytes",
        progress=progress.to_int64(),
        message=@debug.render(Repr(error)),
      )
  }
}

///|
/// Append through and including `delimiter`, or append to EOF.
impl BufRead with fn read_until(self, delimiter, dst) {
  let initial = dst.length()
  while true {
    let available = BufRead::fill_buf(self) catch {
      error => {
        retry_interrupted(error, dst.length() - initial)
        continue
      }
    }
    if available.is_empty() {
      break
    }
    let mut count = available.length()
    for i, byte in available {
      if byte == delimiter {
        count = i + 1
        break
      }
    }
    append_bytes(dst, available[0:count])
    BufRead::consume(self, count)
    if dst[dst.length() - 1] == delimiter {
      break
    }
  }
  dst.length() - initial
}

///|
impl BufRead with fn skip_until(self, delimiter) {
  let scratch : Array[Byte] = []
  BufRead::read_until(self, delimiter, scratch)
}

///|
/// Read a UTF-8 line, including the newline when present.
impl BufRead with fn read_line(self, dst) {
  let bytes : Array[Byte] = []
  let count = BufRead::read_until(self, b'\n', bytes)
  let core_bytes = FixedArray::from_array(bytes[:]).unsafe_reinterpret_as_bytes()
  let line = @utf8.decode(core_bytes[:]) catch {
    _ => raise io_error(InvalidData, "read_line", message="input is not UTF-8")
  }
  dst.write_string(line)
  count
}

///|
/// Read all remaining bytes into an existing array.
pub fn[R : Read] read_to_end(
  reader : R,
  dst : Array[Byte],
) -> Int32 raise IoError {
  let initial = dst.length()
  let scratch = FixedArray::make(8192, (0).to_byte())
  while true {
    let count = Read::read(reader, scratch, 0, scratch.length()) catch {
      error => {
        retry_interrupted(error, dst.length() - initial)
        continue
      }
    }
    validate_progress("read", count, scratch.length())
    if count == 0 {
      break
    }
    append_bytes(dst, scratch.exact_view(end=count))
  }
  dst.length() - initial
}

///|
/// Read all remaining bytes into storage returned as an immutable shared
/// range. The final ownership transfer does not materialize the accumulated
/// payload.
pub fn[R : Read] read_to_shared_bytes(
  reader : R,
  initial_capacity~ : Int32 = 8192,
) -> @buffer.SharedBytes raise IoError {
  if initial_capacity <= 0 {
    raise io_error(
      InvalidInput,
      "read_to_shared_bytes",
      message="initial_capacity must be positive",
    )
  }
  if Read::take_remaining_shared(reader) is Some(bytes) {
    return bytes
  }
  let mut storage = FixedArray::make(initial_capacity, (0).to_byte())
  let probe = FixedArray::make(1, (0).to_byte())
  let mut length = 0
  while true {
    if length == storage.length() {
      let count = Read::read(reader, probe, 0, 1) catch {
        error => {
          retry_interrupted(error, length)
          continue
        }
      }
      validate_progress("read_to_shared_bytes", count, 1)
      if count == 0 {
        break
      }
      let next_capacity = next_shared_capacity(storage.length(), length)
      let grown = FixedArray::make(next_capacity, (0).to_byte())
      FixedArray::unsafe_blit(grown, 0, storage, 0, length)
      grown[length] = probe[0]
      storage = grown
      length += 1
      continue
    }
    let count = Read::read(reader, storage, length, storage.length() - length) catch {
      error => {
        retry_interrupted(error, length)
        continue
      }
    }
    validate_progress("read_to_shared_bytes", count, storage.length() - length)
    if count == 0 {
      break
    }
    length += count
  }
  adopt_shared_storage(storage, 0, length, length)
}
