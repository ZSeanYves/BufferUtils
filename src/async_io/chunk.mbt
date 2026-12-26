///|
/// A ready peer can accept a single byte indefinitely without suspending.
/// Count completed operations so one large chunk also yields to other tasks.
const READY_BUDGET : Int32 = 1024

///|
fn should_yield(operations : Int32) -> Bool {
  operations >= READY_BUDGET || @async.is_being_cancelled()
}

///|
/// Both payloads can be sliced, but only one can escape the write.
#valtype
priv enum Chunk {
  Borrowed(BytesView)
  Shared(BytesView)
}

///|
fn Chunk::len(self : Chunk) -> Int32 {
  match self {
    Borrowed(v) | Shared(v) => v.length()
  }
}

///|
fn Chunk::suffix(self : Chunk, n : Int32) -> Chunk {
  match self {
    Borrowed(v) => Borrowed(v[n:])
    Shared(v) => Shared(v[n:])
  }
}

///|
fn[W : AsyncWrite] Chunk::poll(self : Chunk, w : W) -> Int32? raise {
  match self {
    Borrowed(v) =>
      w.poll_write(v.data(), offset=v.start_offset(), len=v.length())
    Shared(v) => w.poll_write_shared(@buffer.SharedBytes::from_bytes(v))
  }
}

///|
async fn[W : AsyncWrite] Chunk::send(self : Chunk, w : W) -> Int32 {
  match self {
    Borrowed(v) => w.write(v.data(), offset=v.start_offset(), len=v.length())
    Shared(v) => w.write_shared(@buffer.SharedBytes::from_bytes(v))
  }
}

///|
/// A custom write may suspend between committing output and returning a
/// count. Shield that one call unless the sink guarantees cancellation safety.
async fn[W : AsyncWrite] Chunk::wait_write(self : Chunk, w : W) -> Int32 {
  if w.is_write_cancel_safe() {
    self.send(w)
  } else {
    @async.protect_from_cancel(() => self.send(w))
  }
}

///|
fn check_write(n : Int32, left : Int32, done : Int64) -> Unit raise @io.IoError {
  ignore(@io.checked_count(n, left, "write", progress=done))
  if n == 0 {
    raise @io.io_error(WriteZero, "write", progress=done)
  }
}

///|
async fn[W : AsyncWrite] write_some(w : W, part : Chunk, done : Int32) -> Int32 {
  for ;; {
    let n = try {
      match part.poll(w) {
        None => part.wait_write(w)
        Some(n) => n
      }
    } catch {
      @io.IoError::Io(_) as e => {
        retry(e, done.to_int64())
        continue
      }
      e => raise e
    }
    check_write(n, part.len(), done.to_int64())
    return n
  }
}

///|
async fn[W : AsyncWrite] write_chunk(w : W, chunk : Chunk) -> Unit {
  let mut done = 0
  let mut writes = 0
  while done < chunk.len() {
    let n = write_some(w, chunk.suffix(done), done)
    done += n
    writes += 1
    if should_yield(writes) {
      @async.pause()
      writes = 0
    }
  }
}
