///|
pub async fn[R : AsyncRead, W : AsyncWrite] copy(
  reader : R,
  writer : W,
  buffer_size~ : Int32 = 8192,
) -> Int64 {
  if buffer_size <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async copy")
  }
  let first = AsyncRead::try_read_shared(reader, max_len=buffer_size)
  let total = copy_chunks(reader, writer, buffer_size, first?)
  AsyncWrite::flush(writer) catch {
    @syncio.IoError::Io(failure) =>
      raise @syncio.io_error(
        failure.kind,
        failure.operation,
        progress=total,
        path=failure.path,
        context=failure.context,
        raw_code=failure.raw_code,
        message=failure.message,
      )
    err => raise err
  }
  total
}

///|
/// Keep the stream handles and cumulative progress in one object per copy.
/// Each async continuation then retains one reference to this state.
priv struct CopyState[R, W] {
  reader : R
  writer : W
  buffer_size : Int32
  mut total : Int64
  // Scratch storage is allocated only on entry to copy_buffered.
  mut data : FixedArray[Byte]
  mut count : Int32
  on_progress : ((CopyProgress) -> Unit)?
}

///|
async fn[R : AsyncRead, W : AsyncWrite] copy_chunks(
  reader : R,
  writer : W,
  buffer_size : Int32,
  first? : @buffer.SharedBytes,
  on_progress? : (CopyProgress) -> Unit,
) -> Int64 {
  let state : CopyState[R, W] = {
    reader,
    writer,
    buffer_size,
    total: 0L,
    data: [],
    count: 0,
    on_progress,
  }
  try {
    match first {
      Some(chunk) => state.copy_shared(chunk)
      None => state.copy_buffered()
    }
  } catch {
    @syncio.IoError::Io(_) as err => raise err.add_progress(state.total)
    err => raise err
  }
  state.total
}

///|
async fn[R : AsyncRead, W : AsyncWrite] CopyState::copy_shared(
  self : CopyState[R, W],
  first : @buffer.SharedBytes,
) -> Unit {
  // Reuse the closure and replace the range only after its write returns.
  let mut chunk = first
  let write_chunk = async fn() { AsyncWrite::write_shared(self.writer, chunk) }
  while !chunk.is_empty() {
    if chunk.len() > self.buffer_size {
      raise @syncio.io_error(@syncio.ContractViolation, "async shared read")
    }
    let written = checked_shared_progress(
      @async.protect_from_cancel(write_chunk),
      chunk.len(),
    )
    self.total += written.to_int64()
    if written < chunk.len() {
      // No cancellation point until the whole consumed chunk is committed.
      chunk = chunk.suffix(written)
      continue
    }
    if @async.is_being_cancelled() {
      @async.pause()
    }
    guard AsyncRead::try_read_shared(self.reader, max_len=self.buffer_size)
      is Some(next) else {
      return self.copy_buffered()
    }
    chunk = next
  }
}

///|
async fn[R : AsyncRead, W : AsyncWrite] CopyState::copy_buffered(
  self : CopyState[R, W],
) -> Unit {
  self.data = FixedArray::make(self.buffer_size, b'\x00')
  let write_chunk = async fn() {
    AsyncWrite::write(
      self.writer,
      self.data.unsafe_reinterpret_as_bytes(),
      offset=0,
      len=self.count,
    )
  }
  while true {
    // Both full and short writes reach this boundary before the next read.
    if self.count > 0 {
      if self.on_progress is Some(report) {
        report({ bytes_copied: self.total, })
      }
      if @async.is_being_cancelled() {
        break
      }
    }
    self.count = checked_read_count(
      AsyncRead::read(
        self.reader,
        self.data,
        offset=0,
        max_len=self.buffer_size,
      ),
      self.buffer_size,
    )
    if self.count == 0 {
      return
    }
    let written = @async.protect_from_cancel(write_chunk)
    check_write_progress(written, self.count, 0)
    self.total += written.to_int64()
    // Keep the full-write path out of the retry coroutine.
    if written == self.count {
      continue
    }
    @async.protect_from_cancel(() => {
      AsyncWrite::write_all(
        self.writer,
        self.data.unsafe_reinterpret_as_bytes(),
        offset=written,
        len=self.count - written,
      )
    })
    self.total += (self.count - written).to_int64()
  }
  @async.pause()
}

///|
/// Copy both halves concurrently. Each result counts bytes committed to its peer.
pub async fn[A : AsyncRead + AsyncWrite, B : AsyncRead + AsyncWrite] copy_bidirectional(
  left : A,
  right : B,
) -> (Int64, Int64) {
  copy_bidirectional_with_sizes(left, right, 8192, 8192)
}

///|
/// Copy both halves concurrently with independent buffer sizes.
pub async fn[A : AsyncRead + AsyncWrite, B : AsyncRead + AsyncWrite] copy_bidirectional_with_sizes(
  left : A,
  right : B,
  left_to_right_size : Int32,
  right_to_left_size : Int32,
) -> (Int64, Int64) {
  if left_to_right_size <= 0 || right_to_left_size <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async copy bidirectional")
  }
  let mut counts = (0L, 0L)
  @async.with_task_group(group => {
    let left_to_right = group.spawn(() => {
      let count = copy(left, right, buffer_size=left_to_right_size)
      AsyncWrite::shutdown(right)
      count
    })
    let right_to_left = group.spawn(() => {
      let count = copy(right, left, buffer_size=right_to_left_size)
      AsyncWrite::shutdown(left)
      count
    })
    counts = (left_to_right.wait(), right_to_left.wait())
  })
  counts
}
