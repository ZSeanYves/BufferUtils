///|
/// A cancellation-aware buffered writer over an `AsyncWrite` implementation.
pub struct AsyncBufWriter[W] {
  inner : W
  buffer : FixedArray[Byte]
  mut start : Int32
  mut end : Int32
  capacity : Int32
}

///|
pub fn[W] AsyncBufWriter::new(
  inner : W,
  capacity~ : Int32 = 8192,
) -> AsyncBufWriter[W] raise @syncio.IoError {
  if capacity <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "AsyncBufWriter::new")
  }
  {
    inner,
    buffer: FixedArray::make(capacity, (0).to_byte()),
    start: 0,
    end: 0,
    capacity,
  }
}

///|
/// Return the number of bytes currently buffered for writing.
pub fn[W] AsyncBufWriter::buffered_len(self : AsyncBufWriter[W]) -> Int32 {
  self.end - self.start
}

///|
pub fn[W] AsyncBufWriter::get_ref(self : AsyncBufWriter[W]) -> W {
  self.inner
}

///|
pub fn[W] AsyncBufWriter::get_mut(self : AsyncBufWriter[W]) -> W {
  self.inner
}

///|
pub fn[W] AsyncBufWriter::into_parts(
  self : AsyncBufWriter[W],
) -> (W, @buffer.SharedBytes) raise @buffer.BufferError {
  (
    self.inner,
    @buffer.SharedBytes::from_fixed_array(self.buffer, self.start, self.end),
  )
}

///|
async fn[W : AsyncWrite] AsyncBufWriter::flush_buffer(
  self : AsyncBufWriter[W],
) -> Unit {
  while self.buffered_len() > 0 {
    check_cancellation()
    @async.protect_from_cancel(() => {
      let pending = self.buffer.unsafe_reinterpret_as_bytes()
      let count = AsyncWrite::write(
        self.inner,
        pending,
        offset=self.start,
        len=self.buffered_len(),
      )
      if count == 0 {
        raise @syncio.io_error(@syncio.WriteZero, "async buffered flush")
      }
      if count < 0 || count > self.buffered_len() {
        raise @syncio.io_error(
          @syncio.ContractViolation,
          "async buffered flush",
        )
      }
      self.start += count
    })
  }
  self.start = 0
  self.end = 0
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn write(
  self,
  source,
  offset~,
  len~,
) {
  check_range(source.length(), offset, len, "async buffered write")
  if len == 0 {
    return 0
  }
  if self.buffered_len() == 0 && len >= self.capacity {
    return checked_direct_write(
      AsyncWrite::write(self.inner, source, offset~, len~),
      len,
    )
  }
  if self.end == self.capacity {
    self.flush_buffer()
  }
  self.append(source, offset, len)
}

///|
fn checked_direct_write(
  count : Int32,
  len : Int32,
) -> Int32 raise @syncio.IoError {
  if count < 0 || count > len {
    raise @syncio.io_error(@syncio.ContractViolation, "async buffered write")
  }
  count
}

///|
fn[W] AsyncBufWriter::append(
  self : AsyncBufWriter[W],
  source : Bytes,
  offset : Int32,
  len : Int32,
) -> Int32 {
  let count = Int32::min(len, self.capacity - self.end)
  self.buffer.blit_from_bytes(self.end, source, offset, count)
  self.end += count
  count
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn poll_write(
  self,
  source,
  offset~,
  len~,
) {
  check_range(source.length(), offset, len, "async buffered write")
  if len == 0 {
    return Some(0)
  }
  if self.buffered_len() == 0 && len >= self.capacity {
    guard AsyncWrite::poll_write(self.inner, source, offset~, len~) is Some(n) else {
      return None
    }
    return Some(checked_direct_write(n, len))
  }
  if self.end == self.capacity {
    return None
  }
  Some(self.append(source, offset, len))
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn poll_write_shared(
  self,
  source,
) {
  let view = source.as_bytes_view()
  AsyncWrite::poll_write(
    self,
    view.data(),
    offset=view.start_offset(),
    len=source.len(),
  )
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn flush(self) {
  self.flush_buffer()
  AsyncWrite::flush(self.inner)
}

///|
pub impl[W : AsyncWrite] AsyncWrite for AsyncBufWriter[W] with fn shutdown(self) {
  self.flush_buffer()
  AsyncWrite::shutdown(self.inner)
}

///|
pub impl[W : AsyncWrite + AsyncSeek] AsyncSeek for AsyncBufWriter[W] with fn seek(
  self,
  from,
) {
  AsyncWrite::flush(self)
  AsyncSeek::seek(self.inner, from)
}

///|
pub impl[W : AsyncWrite + AsyncSeek] AsyncSeek for AsyncBufWriter[W] with fn stream_position(
  self,
) {
  AsyncWrite::flush(self)
  AsyncSeek::stream_position(self.inner)
}

///|
pub async fn[W : AsyncWrite] AsyncBufWriter::finish(
  self : AsyncBufWriter[W],
) -> W {
  AsyncWrite::flush(self)
  self.inner
}
