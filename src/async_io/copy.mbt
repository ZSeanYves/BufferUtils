///|
/// The number of bytes accepted by the destination at a chunk boundary.
#derive(Eq, @debug.Debug)
pub(all) struct CopyProgress {
  bytes_copied : Int64
}

///|
/// Keep the unwritten suffix in the state itself. A pending writer never
/// advances the source again, even when an earlier short write was ready.
priv enum Step {
  Read
  Write(Chunk)
  Done
}

///|
priv struct Transfer[R, W] {
  reader : R
  writer : W
  size : Int32
  on_progress : ((CopyProgress) -> Unit)?
  mut scratch : FixedArray[Byte]?
  mut step : Step
  mut total : Int64
  mut writes : Int32
}

///|
fn[R, W] Transfer::received(
  self : Transfer[R, W],
  data : @buffer.SharedBytes,
) -> Chunk raise @io.IoError {
  ignore(@io.checked_count(data.len(), self.size, "copy.read"))
  Shared(data.as_bytes_view())
}

///|
fn[R, W] Transfer::filled(
  self : Transfer[R, W],
  data : FixedArray[Byte],
  n : Int32,
) -> Chunk raise @io.IoError {
  ignore(@io.checked_count(n, self.size, "copy.read"))
  Borrowed(data.unsafe_reinterpret_as_bytes()[:n])
}

///|
fn[R, W] Transfer::accepted(
  self : Transfer[R, W],
  part : Chunk,
  n : Int32,
) -> Unit raise @io.IoError {
  check_write(n, part.len(), 0)
  self.total += n.to_int64()
  self.writes += 1
  if n < part.len() {
    self.step = Write(part.suffix(n))
    return
  }
  if self.on_progress is Some(report) {
    report({ bytes_copied: self.total, })
  }
  self.step = Read
}

///|
/// The input has already advanced during Write. Check cancellation before
/// the next read, while still giving other tasks time during short writes.
fn[R, W] Transfer::needs_pause(self : Transfer[R, W]) -> Bool {
  self.writes >= READY_BUDGET ||
  (self.step is Read && @async.is_being_cancelled())
}

///|
/// Stay synchronous while both ends are ready. On return step identifies
/// exactly one operation that needs to suspend, yield, or finish.
fn[R : AsyncRead, W : AsyncWrite] Transfer::drive(
  self : Transfer[R, W],
) -> Unit raise {
  while !self.needs_pause() {
    let part = match self.step {
      Read =>
        match self.scratch {
          None => {
            guard self.reader.poll_read_shared(max_len=self.size) is Some(bytes) else {
              return
            }
            self.received(bytes)
          }
          Some(data) => {
            guard self.reader.poll_read(data, offset=0, max_len=self.size)
              is Some(n) else {
              return
            }
            self.filled(data, n)
          }
        }
      Write(part) => part
      Done => return
    }
    if part.len() == 0 {
      self.step = Done
      return
    }
    // A ready full write needs no intermediate heap state. If polling
    // raises Interrupted, retain the same input for the retry.
    let ready = {
      errdefer {
        self.step = Write(part)
      }
      part.poll(self.writer)
    }
    guard ready is Some(n) else {
      self.step = Write(part)
      return
    }
    self.accepted(part, n)
  }
}

///|
async fn[R : AsyncRead, W : AsyncWrite] Transfer::run(
  self : Transfer[R, W],
) -> Int64 {
  for ;; {
    try {
      self.drive()
      if self.needs_pause() {
        if self.step is Write(_) && !self.writer.is_write_cancel_safe() {
          @async.protect_from_cancel(() => @async.pause())
        } else {
          @async.pause()
        }
        self.writes = 0
        continue
      }
      match self.step {
        Done => break
        Read =>
          match self.scratch {
            Some(data) =>
              self.step = Write(
                self.filled(
                  data,
                  self.reader.read(data, offset=0, max_len=self.size),
                ),
              )
            None =>
              match self.reader.try_read_shared(max_len=self.size) {
                Some(bytes) => self.step = Write(self.received(bytes))
                None =>
                  self.scratch = Some(FixedArray::make(self.size, b'\x00'))
              }
          }
        Write(part) => self.accepted(part, part.wait_write(self.writer))
      }
    } catch {
      @io.IoError::Io(_) as e => retry(e, self.total)
      e => raise e
    }
  }
  self.writer.flush() catch {
    @io.IoError::Io(_) as e => raise e.with_progress(self.total)
    e => raise e
  }
  self.total
}

///|
/// Move data through a single bounded scratch allocation, or pass shared
/// slices directly. A successful copy includes flushing the destination.
/// On an I/O failure progress records its accepted prefix.
/// A pending cancel-safe write can be cancelled under backpressure. With
/// other writers, finish the current chunk before starting another read.
pub async fn[R : AsyncRead, W : AsyncWrite] copy(
  reader : R,
  writer : W,
  buffer_size~ : Int32 = @io.DEFAULT_CAPACITY,
  on_progress? : (CopyProgress) -> Unit,
) -> Int64 {
  guard buffer_size > 0 else { raise @io.io_error(InvalidInput, "copy") }
  let t : Transfer[R, W] = {
    reader,
    writer,
    size: buffer_size,
    on_progress,
    scratch: None,
    step: Read,
    total: 0,
    writes: 0,
  }
  t.run()
}

///|
pub async fn[R : AsyncRead] read_to_shared_bytes(r : R) -> @buffer.SharedBytes {
  let output = AsyncMemoryWriter::new()
  ignore(copy(r, output))
  output.to_shared_bytes()
}

///|
async fn[R : AsyncRead, W : AsyncWrite] one_direction(
  r : R,
  w : W,
  size : Int32,
) -> Int64 {
  let sent = copy(r, w, buffer_size=size)
  w.shutdown() catch {
    @io.IoError::Io(_) as e => raise e.with_progress(sent)
    e => raise e
  }
  sent
}

///|
/// Copy concurrently. EOF half-closes the peer's write direction only.
pub async fn[A : AsyncRead + AsyncWrite, B : AsyncRead + AsyncWrite] copy_bidirectional_with_sizes(
  a : A,
  b : B,
  ab : Int32,
  ba : Int32,
) -> (Int64, Int64) {
  guard ab > 0 && ba > 0 else {
    raise @io.io_error(InvalidInput, "copy_bidirectional")
  }
  let mut result = (0L, 0L)
  @async.with_task_group(group => {
    let left = group.spawn(() => one_direction(a, b, ab))
    let right = group.spawn(() => one_direction(b, a, ba))
    result = (left.wait(), right.wait())
  })
  result
}

///|
pub async fn[A : AsyncRead + AsyncWrite, B : AsyncRead + AsyncWrite] copy_bidirectional(
  a : A,
  b : B,
) -> (Int64, Int64) {
  copy_bidirectional_with_sizes(
    a,
    b,
    @io.DEFAULT_CAPACITY,
    @io.DEFAULT_CAPACITY,
  )
}
