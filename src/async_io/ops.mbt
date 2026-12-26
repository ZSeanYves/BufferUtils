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
async fn[R : AsyncRead, W : AsyncWrite] copy_chunks(
  reader : R,
  writer : W,
  buffer_size : Int32,
  first? : @buffer.SharedBytes,
  on_progress? : (CopyProgress) -> Unit,
) -> Int64 {
  let mut total = 0L
  try {
    // Only allocate scratch storage when the source cannot hand off ranges.
    let mut next = first
    while next is Some(chunk) {
      if chunk.is_empty() {
        return total
      }
      if chunk.len() > buffer_size {
        raise @syncio.io_error(@syncio.ContractViolation, "async shared read")
      }
      @async.protect_from_cancel(() => {
        drain_shared(writer, chunk, cancel_between_writes=false)
      })
      total += chunk.len().to_int64()
      if @async.is_being_cancelled() {
        @async.pause()
      }
      next = AsyncRead::try_read_shared(reader, max_len=buffer_size)
    }
    let buffer = FixedArray::make(buffer_size, b'\x00')
    let bytes = buffer.unsafe_reinterpret_as_bytes()
    // Only one write is in flight. Reuse its closure as well as its storage.
    let mut count = 0
    let write_chunk = async fn() {
      AsyncWrite::write(writer, bytes, offset=0, len=count)
    }
    while true {
      // Keep the ready path in this coroutine. An async helper for each
      // read and cancellation check adds two continuations per chunk.
      count = checked_read_count(
        AsyncRead::read(reader, buffer, offset=0, max_len=buffer_size),
        buffer_size,
      )
      if count == 0 {
        break
      }
      let written = @async.protect_from_cancel(write_chunk)
      check_write_progress(written, count, 0)
      total += written.to_int64()
      if written < count {
        // Finish the consumed chunk before observing cancellation. The outer
        // error handler already accounts for the prefix committed above.
        @async.protect_from_cancel(() => {
          AsyncWrite::write_all(
            writer,
            bytes,
            offset=written,
            len=count - written,
          )
        })
        total += (count - written).to_int64()
      }
      if on_progress is Some(report) {
        report({ bytes_copied: total, })
      }
      if @async.is_being_cancelled() {
        @async.pause()
      }
    }
  } catch {
    @syncio.IoError::Io(_) as err => raise err.add_progress(total)
    err => raise err
  }
  total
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
