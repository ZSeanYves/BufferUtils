///|
/// The origin used by asynchronous seek operations.
#derive(Eq, @debug.Debug)
pub(all) enum AsyncSeekFrom {
  Start(Int64)
  Current(Int64)
  End(Int64)
}

///|
/// A cancellation-aware asynchronous byte reader.
/// Use the caller's destination only until the read returns.
pub(open) trait AsyncRead {
  async fn read(Self, FixedArray[Byte], offset? : Int32, max_len? : Int32) -> Int32
  /// Attempt one nonblocking read. Some(n) consumes n bytes, including
  /// Some(0) at EOF for a nonempty request. None leaves the stream and
  /// destination untouched. The caller can then await read for wakeup.
  fn poll_read(Self, FixedArray[Byte], offset~ : Int32, max_len~ : Int32) -> Int32? raise = _
  /// Attempt a shared read now. None defers to try_read_shared without
  /// consuming input. An empty range indicates EOF for a nonempty request.
  fn poll_read_shared(Self, max_len~ : Int32) -> @buffer.SharedBytes? raise = _
  /// Return an owned range of at most max_len bytes, empty at EOF.
  /// None leaves the stream untouched and requests the reusable buffer path.
  async fn try_read_shared(Self, max_len~ : Int32) -> @buffer.SharedBytes? = _
  async fn read_exact(Self, FixedArray[Byte], offset? : Int32, len? : Int32) -> Unit = _
  async fn read_to_end(Self) -> Bytes = _
  async fn read_u8(Self) -> Byte = _
  async fn read_i8(Self) -> Int32 = _
  async fn read_u16_be(Self) -> UInt16 = _
  async fn read_u16_le(Self) -> UInt16 = _
  async fn read_i16_be(Self) -> Int16 = _
  async fn read_i16_le(Self) -> Int16 = _
  async fn read_u32_be(Self) -> UInt32 = _
  async fn read_u32_le(Self) -> UInt32 = _
  async fn read_i32_be(Self) -> Int32 = _
  async fn read_i32_le(Self) -> Int32 = _
  async fn read_f32_be(Self) -> Float = _
  async fn read_f32_le(Self) -> Float = _
  async fn read_u64_be(Self) -> UInt64 = _
  async fn read_u64_le(Self) -> UInt64 = _
  async fn read_i64_be(Self) -> Int64 = _
  async fn read_i64_le(Self) -> Int64 = _
  async fn read_f64_be(Self) -> Double = _
  async fn read_f64_le(Self) -> Double = _
}

///|
async fn[R : AsyncRead] read_unsigned(
  reader : R,
  width : Int32,
  little_endian : Bool,
) -> UInt64 {
  let data = FixedArray::make(width, (0).to_byte())
  AsyncRead::read_exact(reader, data)
  let mut value = 0UL
  for i in 0..<width {
    let index = if little_endian { width - 1 - i } else { i }
    value = (value << 8) | data[index].to_uint64()
  }
  value
}

///|
impl AsyncRead with fn read_u8(self) {
  read_unsigned(self, 1, false).to_byte()
}

///|
impl AsyncRead with fn read_i8(self) {
  let value = read_unsigned(self, 1, false).to_int()
  if value < 128 {
    value
  } else {
    value - 256
  }
}

///|
impl AsyncRead with fn read_u16_be(self) {
  read_unsigned(self, 2, false).to_uint16()
}

///|
impl AsyncRead with fn read_u16_le(self) {
  read_unsigned(self, 2, true).to_uint16()
}

///|
impl AsyncRead with fn read_i16_be(self) {
  Int16::reinterpret_from_uint16(read_unsigned(self, 2, false).to_uint16())
}

///|
impl AsyncRead with fn read_i16_le(self) {
  Int16::reinterpret_from_uint16(read_unsigned(self, 2, true).to_uint16())
}

///|
impl AsyncRead with fn read_u32_be(self) {
  read_unsigned(self, 4, false).to_uint()
}

///|
impl AsyncRead with fn read_u32_le(self) {
  read_unsigned(self, 4, true).to_uint()
}

///|
impl AsyncRead with fn read_i32_be(self) {
  read_unsigned(self, 4, false).to_uint().reinterpret_as_int()
}

///|
impl AsyncRead with fn read_i32_le(self) {
  read_unsigned(self, 4, true).to_uint().reinterpret_as_int()
}

///|
impl AsyncRead with fn read_f32_be(self) {
  Float::reinterpret_from_uint(read_unsigned(self, 4, false).to_uint())
}

///|
impl AsyncRead with fn read_f32_le(self) {
  Float::reinterpret_from_uint(read_unsigned(self, 4, true).to_uint())
}

///|
impl AsyncRead with fn read_u64_be(self) {
  read_unsigned(self, 8, false)
}

///|
impl AsyncRead with fn read_u64_le(self) {
  read_unsigned(self, 8, true)
}

///|
impl AsyncRead with fn read_i64_be(self) {
  read_unsigned(self, 8, false).reinterpret_as_int64()
}

///|
impl AsyncRead with fn read_i64_le(self) {
  read_unsigned(self, 8, true).reinterpret_as_int64()
}

///|
impl AsyncRead with fn read_f64_be(self) {
  read_unsigned(self, 8, false).reinterpret_as_double()
}

///|
impl AsyncRead with fn read_f64_le(self) {
  read_unsigned(self, 8, true).reinterpret_as_double()
}

///|
#inline
fn[R : AsyncRead] poll_read_checked(
  reader : R,
  destination : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32? raise {
  match AsyncRead::poll_read(reader, destination, offset~, max_len=len) {
    Some(n) => Some(checked_read_count(n, len))
    None => None
  }
}

///|
/// Validate progress before publishing it to a buffer or consuming it.
#inline
async fn[R : AsyncRead] read_checked(
  reader : R,
  destination : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32 {
  if poll_read_checked(reader, destination, offset, len) is Some(n) {
    return n
  }
  checked_read_count(
    AsyncRead::read(reader, destination, offset~, max_len=len),
    len,
  )
}

///|
#inline
fn checked_read_count(
  count : Int32,
  len : Int32,
) -> Int32 raise @syncio.IoError {
  if count < 0 || count > len {
    raise @syncio.io_error(@syncio.ContractViolation, "async read")
  }
  count
}

///|
impl AsyncRead with fn read_exact(
  self,
  destination,
  offset~ = 0,
  len~ = destination.length() - offset,
) {
  if offset < 0 || len < 0 || offset > destination.length() - len {
    raise @syncio.io_error(@syncio.InvalidInput, "async read_exact")
  }
  for progress = 0; progress < len; {
    let count = read_checked(
      self,
      destination,
      offset + progress,
      len - progress,
    ) catch {
      @syncio.IoError::Io(_) as err =>
        raise err.add_progress(progress.to_int64())
      err => raise err
    }
    if count == 0 {
      raise @syncio.io_error(
        @syncio.UnexpectedEof,
        "async read_exact",
        progress=progress.to_int64(),
      )
    }
    continue progress + count
  }
}

///|
impl AsyncRead with fn poll_read(_self, _destination, offset~, max_len~) {
  ignore(offset)
  ignore(max_len)
  None
}

///|
impl AsyncRead with fn poll_read_shared(_self, max_len~) {
  ignore(max_len)
  None
}

///|
impl AsyncRead with fn try_read_shared(_self, max_len~) {
  ignore(max_len)
  None
}

///|
impl AsyncRead with fn read_to_end(self) {
  read_to_shared_bytes(self).to_bytes()
}

///|
/// A cancellation-aware asynchronous byte writer.
/// Copy any bytes that need to outlive the write, including queued output.
pub(open) trait AsyncWrite {
  async fn write(Self, Bytes, offset~ : Int32, len~ : Int32) -> Int32
  /// Attempt one nonblocking write. Some(n) commits the first n bytes.
  /// None commits nothing and defers to write. Never retain borrowed bytes.
  fn poll_write(Self, Bytes, offset~ : Int32, len~ : Int32) -> Int32? raise = _
  /// Like poll_write, but the accepted immutable range may be retained.
  /// None defers to write_shared, preserving its ownership semantics.
  fn poll_write_shared(Self, @buffer.SharedBytes) -> Int32? raise = _
  /// The range is immutable and may be retained after this call.
  async fn write_shared(Self, @buffer.SharedBytes) -> Int32 = _
  async fn flush(Self) -> Unit
  async fn shutdown(Self) -> Unit = _
  async fn write_all(Self, Bytes, offset? : Int32, len? : Int32) -> Unit = _
  async fn write_u8(Self, Byte) -> Unit = _
  async fn write_i8(Self, Int32) -> Unit = _
  async fn write_u16_be(Self, UInt16) -> Unit = _
  async fn write_u16_le(Self, UInt16) -> Unit = _
  async fn write_i16_be(Self, Int16) -> Unit = _
  async fn write_i16_le(Self, Int16) -> Unit = _
  async fn write_u32_be(Self, UInt32) -> Unit = _
  async fn write_u32_le(Self, UInt32) -> Unit = _
  async fn write_i32_be(Self, Int32) -> Unit = _
  async fn write_i32_le(Self, Int32) -> Unit = _
  async fn write_f32_be(Self, Float) -> Unit = _
  async fn write_f32_le(Self, Float) -> Unit = _
  async fn write_u64_be(Self, UInt64) -> Unit = _
  async fn write_u64_le(Self, UInt64) -> Unit = _
  async fn write_i64_be(Self, Int64) -> Unit = _
  async fn write_i64_le(Self, Int64) -> Unit = _
  async fn write_f64_be(Self, Double) -> Unit = _
  async fn write_f64_le(Self, Double) -> Unit = _
}

///|
impl AsyncWrite with fn poll_write(_self, _source, offset~, len~) {
  ignore(offset)
  ignore(len)
  None
}

///|
impl AsyncWrite with fn poll_write_shared(_self, _source) {
  None
}

///|
async fn[W : AsyncWrite] write_integer(
  writer : W,
  value : UInt64,
  width : Int32,
  little_endian : Bool,
) -> Unit {
  let buffer = FixedArray::make(width, (0).to_byte())
  for index in 0..<width {
    let shift = if little_endian { index * 8 } else { (width - index - 1) * 8 }
    buffer[index] = (value >> shift).to_byte()
  }
  AsyncWrite::write_all(writer, buffer.unsafe_reinterpret_as_bytes())
}

///|
impl AsyncWrite with fn write_u8(self, value) {
  write_integer(self, value.to_uint64(), 1, false)
}

///|
impl AsyncWrite with fn write_i8(self, value) {
  if value < -128 || value > 127 {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "async write_i8",
      message="i8 value is outside [-128, 127]",
    )
  }
  write_integer(self, (value & 0xFF).to_uint64(), 1, false)
}

///|
impl AsyncWrite with fn write_u16_be(self, value) {
  write_integer(self, value.to_uint64(), 2, false)
}

///|
impl AsyncWrite with fn write_u16_le(self, value) {
  write_integer(self, value.to_uint64(), 2, true)
}

///|
impl AsyncWrite with fn write_i16_be(self, value) {
  write_integer(self, value.reinterpret_as_uint16().to_uint64(), 2, false)
}

///|
impl AsyncWrite with fn write_i16_le(self, value) {
  write_integer(self, value.reinterpret_as_uint16().to_uint64(), 2, true)
}

///|
impl AsyncWrite with fn write_u32_be(self, value) {
  write_integer(self, value.to_uint64(), 4, false)
}

///|
impl AsyncWrite with fn write_u32_le(self, value) {
  write_integer(self, value.to_uint64(), 4, true)
}

///|
impl AsyncWrite with fn write_i32_be(self, value) {
  write_integer(self, value.reinterpret_as_uint().to_uint64(), 4, false)
}

///|
impl AsyncWrite with fn write_i32_le(self, value) {
  write_integer(self, value.reinterpret_as_uint().to_uint64(), 4, true)
}

///|
impl AsyncWrite with fn write_f32_be(self, value) {
  write_integer(self, value.reinterpret_as_uint().to_uint64(), 4, false)
}

///|
impl AsyncWrite with fn write_f32_le(self, value) {
  write_integer(self, value.reinterpret_as_uint().to_uint64(), 4, true)
}

///|
impl AsyncWrite with fn write_u64_be(self, value) {
  write_integer(self, value, 8, false)
}

///|
impl AsyncWrite with fn write_u64_le(self, value) {
  write_integer(self, value, 8, true)
}

///|
impl AsyncWrite with fn write_i64_be(self, value) {
  write_integer(self, value.reinterpret_as_uint64(), 8, false)
}

///|
impl AsyncWrite with fn write_i64_le(self, value) {
  write_integer(self, value.reinterpret_as_uint64(), 8, true)
}

///|
impl AsyncWrite with fn write_f64_be(self, value) {
  write_integer(self, value.reinterpret_as_uint64(), 8, false)
}

///|
impl AsyncWrite with fn write_f64_le(self, value) {
  write_integer(self, value.reinterpret_as_uint64(), 8, true)
}

///|
impl AsyncWrite with fn shutdown(self) {
  AsyncWrite::flush(self)
}

///|
impl AsyncWrite with fn write_all(
  self,
  source,
  offset~ = 0,
  len~ = source.length() - offset,
) {
  if offset < 0 || len < 0 || offset > source.length() - len {
    raise @syncio.io_error(@syncio.InvalidInput, "async write_all")
  }
  for progress = 0; progress < len; {
    let count = try {
      let start = offset + progress
      let remaining = len - progress
      match self.poll_write(source, offset=start, len=remaining) {
        Some(n) => n
        None => self.write(source, offset=start, len=remaining)
      }
    } catch {
      @syncio.IoError::Io(_) as err =>
        raise err.add_progress(progress.to_int64())
      err => raise err
    }
    check_write_progress(count, len - progress, progress)
    continue progress + count
  }
}

///|
#inline
fn check_write_progress(
  count : Int32,
  remaining : Int32,
  progress : Int32,
) -> Unit raise @syncio.IoError {
  if count <= 0 || count > remaining {
    raise @syncio.io_error(
      if count == 0 {
        @syncio.WriteZero
      } else {
        @syncio.ContractViolation
      },
      "async write_all",
      progress=progress.to_int64(),
    )
  }
}

///|
pub(open) trait AsyncBufRead: AsyncRead {
  /// The returned view borrows the reader's internal fixed buffer and is
  /// invalidated by the next reader operation.
  async fn fill_buf(Self) -> ArrayView[Byte]
  fn consume(Self, Int32) -> Unit raise @syncio.IoError
  async fn has_data_left(Self) -> Bool = _
  async fn read_until(Self, Byte) -> Bytes = _
}

///|
impl AsyncBufRead with fn has_data_left(self) {
  !AsyncBufRead::fill_buf(self).is_empty()
}

///|
impl AsyncBufRead with fn read_until(self, delimiter) {
  let output : Array[Byte] = []
  while true {
    let chunk = self.fill_buf()
    if chunk.is_empty() {
      break
    }
    let mut consumed = chunk.length()
    for i in 0..<chunk.length() {
      if chunk[i] == delimiter {
        consumed = i + 1
        break
      }
    }
    let output_start = output.length()
    if consumed > 2147483647 - output_start {
      raise @syncio.io_error(
        @syncio.InvalidInput,
        "async read_until",
        message="byte sequence exceeds the maximum array length",
      )
    }
    let required = output_start + consumed
    if required > output.capacity() {
      let doubled = if output.capacity() > 1073741823 {
        2147483647
      } else {
        Int32::max(1, output.capacity() * 2)
      }
      output.reserve_capacity(Int32::max(required, doubled))
    }
    output.resize(required, (0).to_byte())
    chunk[0:consumed].blit_to(output, dst_offset=output_start)
    self.consume(consumed)
    if output[output.length() - 1] == delimiter {
      return Bytes::from_array(output)
    }
  }
  Bytes::from_array(output)
}

///|
pub(open) trait AsyncSeek {
  async fn seek(Self, AsyncSeekFrom) -> Int64
  async fn stream_position(Self) -> Int64 = _
  async fn rewind(Self) -> Unit = _
}

///|
impl AsyncSeek with fn stream_position(self) {
  self.seek(Current(0L))
}

///|
impl AsyncSeek with fn rewind(self) {
  ignore(self.seek(Start(0L)))
}

///|
pub(open) trait AsyncClose {
  async fn close(Self) -> Unit
  fn is_closed(Self) -> Bool
}

///|
pub async fn[R : AsyncRead] read_to_end(reader : R) -> Bytes {
  AsyncRead::read_to_end(reader)
}

///|
#inline
async fn[R : AsyncRead] first_shared(
  reader : R,
  limit : Int32,
) -> @buffer.SharedBytes? {
  match AsyncRead::poll_read_shared(reader, max_len=limit) {
    Some(_) as ready => ready
    None => AsyncRead::try_read_shared(reader, max_len=limit)
  }
}

///|
/// Read all remaining bytes, preserving a contiguous shared backing when possible.
pub async fn[R : AsyncRead] read_to_shared_bytes(
  reader : R,
) -> @buffer.SharedBytes {
  let chunk_size = 8192
  // A shared reader can transfer its payload. A plain reader can instead
  // fill the final allocation directly, avoiding a scratch-to-sink copy.
  if first_shared(reader, chunk_size) is Some(first) {
    let output = AsyncMemoryWriter::new()
    ignore(copy_chunks(reader, output, chunk_size, first~))
    return output.to_shared_bytes()
  }
  let mut data = FixedArray::make(chunk_size, b'\x00')
  let mut used = 0
  try {
    while true {
      if used == data.length() {
        // Avoid growing a full buffer just to discover EOF.
        let probe = FixedArray::make(1, b'\x00')
        if read_checked(reader, probe, 0, 1) == 0 {
          break
        }
        if used == 2147483647 {
          raise @syncio.io_error(@syncio.OutOfMemory, "async shared read")
        }
        let capacity = if used > 1073741823 { 2147483647 } else { used * 2 }
        let grown = FixedArray::make(capacity, b'\x00')
        data.blit_to(grown, len=used)
        grown[used] = probe[0]
        data = grown
        used += 1
      } else {
        let n = read_checked(reader, data, used, data.length() - used)
        if n == 0 {
          break
        }
        used += n
      }
      check_cancellation()
    }
  } catch {
    @syncio.IoError::Io(_) as err => raise err.add_progress(used.to_int64())
    err => raise err
  }
  @buffer.SharedBytes::unsafe_adopt_fixed_array(data, 0, used)
}

///|
pub async fn[W : AsyncWrite] write_all(writer : W, bytes : Bytes) -> Unit {
  AsyncWrite::write_all(writer, bytes)
}

///|
impl AsyncWrite with fn write_shared(self, source) {
  let (data, start) = {
    let view = source.as_bytes_view()
    (view.data(), view.start_offset())
  }
  self.write(data, offset=start, len=source.len())
}

///|
/// Write one immutable range. A queue may retain its backing without copying.
pub async fn[W : AsyncWrite] write_shared(
  writer : W,
  source : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Int32 {
  if offset < 0 || len < 0 || offset > source.len() - len {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "async write_shared",
      message="source range is invalid",
    )
  }
  checked_shared_write_count(
    AsyncWrite::write_shared(writer, source.slice(offset, offset + len)),
    len,
  )
}

///|
fn checked_shared_write_count(
  count : Int32,
  len : Int32,
) -> Int32 raise @syncio.IoError {
  if count < 0 || count > len {
    raise @syncio.io_error(@syncio.ContractViolation, "async write_shared")
  }
  count
}

///|
/// Single writes may return zero. A drain or copy must make progress.
fn checked_shared_progress(
  count : Int32,
  len : Int32,
) -> Int32 raise @syncio.IoError {
  if count == 0 {
    raise @syncio.io_error(@syncio.WriteZero, "async write_all_shared")
  }
  checked_shared_write_count(count, len)
}

///|
/// A ready stream may never suspend outside a protected operation. Observe a
/// pending cancellation before starting another operation.
#inline
async fn check_cancellation() -> Unit noraise {
  if @async.is_being_cancelled() {
    @async.pause()
  }
}

///|
/// Write an entire shared range, retrying short writes in a
/// cancellation-protected unit for each underlying write.
pub async fn[W : AsyncWrite] write_all_shared(
  writer : W,
  source : @buffer.SharedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Unit {
  if offset < 0 || len < 0 || offset > source.len() - len {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "async write_all_shared",
      message="source range is invalid",
    )
  }
  let mut progress = 0
  try {
    while progress < len {
      check_cancellation()
      let remaining = source.slice(offset + progress, offset + len)
      let count = match AsyncWrite::poll_write_shared(writer, remaining) {
        Some(n) => n
        None =>
          @async.protect_from_cancel(() => {
            AsyncWrite::write_shared(writer, remaining)
          })
      }
      progress += checked_shared_progress(count, remaining.len())
    }
  } catch {
    @syncio.IoError::Io(_) as error =>
      raise error.add_progress(progress.to_int64())
    error => raise error
  }
}
