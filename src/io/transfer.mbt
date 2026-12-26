///|
/// Default size of a streaming scratch buffer, in bytes.
pub const DEFAULT_CAPACITY : Int32 = 8192

///|
/// Exact reads and writes share one progress and retry policy.
#locals(step)
fn complete(
  op : String,
  size : Int32,
  stalled : IoErrorKind,
  step : (Int32, Int32) -> Int32 raise IoError,
) -> Unit raise IoError {
  let mut done = 0
  while done < size {
    let left = size - done
    let n = step(done, left) catch {
      e => {
        e.retry_or_raise(done.to_int64())
        continue
      }
    }
    ignore(checked_count(n, left, op, progress=done.to_int64()))
    if n == 0 {
      raise io_error(stalled, op, progress=done.to_int64())
    }
    done += n
  }
}

///|
fn[R : Read] read_some(
  r : R,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
  done : Int64,
) -> Int32 raise IoError {
  for ;; {
    let n = r.read(dst, offset, len) catch {
      e => {
        e.retry_or_raise(done)
        continue
      }
    }
    return checked_count(n, len, "read", progress=done)
  }
}

///|
/// Copy with bounded working storage. As in std::io::copy the caller owns
/// the decision to flush. On failure, progress counts destination bytes.
pub fn[R : Read, W : Write] copy(
  r : R,
  w : W,
  buffer_size~ : Int32 = DEFAULT_CAPACITY,
) -> Int64 raise IoError {
  guard buffer_size > 0 else { raise io_error(InvalidInput, "copy") }
  let mut scratch : FixedArray[Byte]? = None
  let mut total = 0L
  for ;; {
    let part = r.try_read_shared(buffer_size) catch {
      e => {
        e.retry_or_raise(total)
        continue
      }
    }
    match part {
      Some(bytes) => {
        let n = checked_count(bytes.len(), buffer_size, "copy", progress=total)
        if n == 0 {
          return total
        }
        write_all_shared(w, bytes) catch {
          e => raise e.add_progress(total)
        }
        total += n.to_int64()
      }
      None => {
        let tmp = match scratch {
          Some(data) => data
          None => {
            let data = FixedArray::make(buffer_size, b'\x00')
            scratch = Some(data)
            data
          }
        }
        let n = read_some(r, tmp, 0, buffer_size, total)
        if n == 0 {
          return total
        }
        write_all_bytes(w, tmp.unsafe_reinterpret_as_bytes(), len=n) catch {
          e => raise e.add_progress(total)
        }
        total += n.to_int64()
      }
    }
  }
}

///|
/// Append to an existing array. Any completed prefix survives a read error.
pub fn[R : Read] read_to_end(r : R, dst : Array[Byte]) -> Int32 raise IoError {
  let start = dst.length()
  let tmp = FixedArray::make(DEFAULT_CAPACITY, b'\x00')
  for ;; {
    let done = dst.length() - start
    let n = read_some(r, tmp, 0, tmp.length(), done.to_int64())
    if n == 0 {
      return done
    }
    if n > 0x7fffffff - dst.length() {
      raise io_error(OutOfMemory, "read_to_end", progress=done.to_int64())
    }
    tmp[:n].blit_to(dst, dst_offset=dst.length())
  }
}

///|
/// Take an immutable remainder when available. Otherwise read directly
/// into the future backing and probe for EOF before doubling an exact fit.
pub fn[R : Read] read_to_shared_bytes(
  r : R,
  initial_capacity~ : Int32 = DEFAULT_CAPACITY,
) -> @buffer.SharedBytes raise IoError {
  guard initial_capacity > 0 else {
    raise io_error(InvalidInput, "read_to_shared_bytes")
  }
  if r.take_remaining_shared() is Some(bytes) {
    return bytes
  }
  let mut data = FixedArray::make(initial_capacity, b'\x00')
  let mut used = 0
  for ;; {
    if used == data.length() {
      let probe = FixedArray::make(1, b'\x00')
      if read_some(r, probe, 0, 1, used.to_int64()) == 0 {
        break
      }
      if used == 0x7fffffff {
        raise io_error(
          OutOfMemory,
          "read_to_shared_bytes",
          progress=used.to_int64(),
        )
      }
      let capacity = used + used.min(0x7fffffff - used)
      data = data.make_and_blit(allocate_len=capacity, init=b'\x00', len=used)
      data[used] = probe[0]
      used += 1
    } else {
      let n = read_some(r, data, used, data.length() - used, used.to_int64())
      if n == 0 {
        break
      }
      used += n
    }
  }
  try! @buffer.SharedBytes::unsafe_adopt_fixed_array(data, 0, used)
}

///|
pub fn[R : Read] read_to_string(r : R) -> String raise IoError {
  let data = read_to_shared_bytes(r)
  @utf8.decode(data.as_bytes_view()) catch {
    _ =>
      raise io_error(
        InvalidData,
        "read_to_string",
        progress=data.len().to_int64(),
      )
  }
}
