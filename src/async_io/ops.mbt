///|
pub async fn[R : AsyncRead, W : AsyncWrite] copy(
  reader : R,
  writer : W,
  buffer_size~ : Int32 = 8192,
) -> Int64 {
  if buffer_size <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async copy")
  }
  let first = first_shared(reader, buffer_size)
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
  mut offset : Int32
  mut chunk : @buffer.SharedBytes
  mut budget : Int32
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
    offset: 0,
    chunk: empty_chunk,
    budget: ready_chunk_budget,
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
// A ready stream can otherwise run indefinitely without suspending. Only
// yield at a chunk boundary, never between a read and its last short write.
let ready_chunk_budget = 4096

///|
fn[R, W] CopyState::should_yield(self : CopyState[R, W]) -> Bool {
  self.budget -= 1
  if self.budget == 0 {
    self.budget = ready_chunk_budget
    return true
  }
  @async.is_being_cancelled()
}

///|
priv enum CopyStep {
  Read
  Write
  Yield
  Done
}

///|
fn[R, W] CopyState::commit_shared(
  self : CopyState[R, W],
  written : Int32,
) -> Bool raise {
  let count = checked_shared_progress(written, self.chunk.len())
  self.total += count.to_int64()
  if count < self.chunk.len() {
    self.chunk = self.chunk.suffix(count)
    return false
  }
  self.chunk = empty_chunk
  self.should_yield()
}

///|
/// Keep the hot loop synchronous. Even an untaken await in this loop can
/// make the native backend allocate continuations for every ready chunk.
fn[R : AsyncRead, W : AsyncWrite] CopyState::poll_shared(
  self : CopyState[R, W],
) -> CopyStep raise {
  for ;; {
    if self.chunk.is_empty() {
      guard AsyncRead::poll_read_shared(self.reader, max_len=self.buffer_size)
        is Some(chunk) else {
        return Read
      }
      if chunk.is_empty() {
        return Done
      }
      self.chunk = chunk
    }
    if self.chunk.len() > self.buffer_size {
      raise @syncio.io_error(@syncio.ContractViolation, "async shared read")
    }
    guard AsyncWrite::poll_write_shared(self.writer, self.chunk) is Some(n) else {
      return Write
    }
    if self.commit_shared(n) {
      return Yield
    }
  }
}

///|
async fn[R : AsyncRead, W : AsyncWrite] CopyState::copy_shared(
  self : CopyState[R, W],
  first : @buffer.SharedBytes,
) -> Unit {
  if first.is_empty() {
    return
  }
  self.chunk = first
  let write_chunk = async fn() {
    AsyncWrite::write_shared(self.writer, self.chunk)
  }
  for ;; {
    match self.poll_shared() {
      Done => return
      Yield => @async.pause()
      Read => {
        guard AsyncRead::try_read_shared(self.reader, max_len=self.buffer_size)
          is Some(chunk) else {
          return self.copy_buffered()
        }
        if chunk.is_empty() {
          return
        }
        self.chunk = chunk
      }
      Write =>
        if self.commit_shared(@async.protect_from_cancel(write_chunk)) {
          @async.pause()
        }
    }
  }
}

///|
fn[R, W] CopyState::commit_buffered(
  self : CopyState[R, W],
  written : Int32,
) -> Unit raise @syncio.IoError {
  check_write_progress(written, self.count - self.offset, 0)
  self.offset += written
  self.total += written.to_int64()
}

///|
fn[R, W : AsyncWrite] CopyState::write_ready(
  self : CopyState[R, W],
) -> Bool raise {
  guard AsyncWrite::poll_write(
      self.writer,
      self.data.unsafe_reinterpret_as_bytes(),
      offset=self.offset,
      len=self.count - self.offset,
    )
    is Some(n) else {
    return false
  }
  self.commit_buffered(n)
  true
}

///|
fn[R : AsyncRead, W : AsyncWrite] CopyState::poll_buffered(
  self : CopyState[R, W],
) -> CopyStep raise {
  for ;; {
    if self.count == 0 {
      guard poll_read_checked(self.reader, self.data, 0, self.buffer_size)
        is Some(n) else {
        return Read
      }
      self.count = n
      if self.count == 0 {
        return Done
      }
    }
    while self.offset < self.count {
      if !self.write_ready() {
        return Write
      }
    }
    self.offset = 0
    self.count = 0
    if self.on_progress is Some(report) {
      report({ bytes_copied: self.total, })
    }
    if self.should_yield() {
      return Yield
    }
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
      offset=self.offset,
      len=self.count - self.offset,
    )
  }
  for ;; {
    match self.poll_buffered() {
      Done => return
      Yield => {
        @async.pause()
        continue
      }
      Read => {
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
        // Finish the common asynchronous read + write in one iteration.
        if self.write_ready() {
          continue
        }
        self.commit_buffered(@async.protect_from_cancel(write_chunk))
        continue
      }
      Write => {
        self.commit_buffered(@async.protect_from_cancel(write_chunk))
        continue
      }
    }
  }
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
