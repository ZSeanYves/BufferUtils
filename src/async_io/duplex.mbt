///|
/// Each direction has one byte budget, including a partially consumed
/// head. Core async tasks run cooperatively, so checking a condition and
/// registering a waiter must not be separated by a suspension.
priv struct Direction {
  limit : Int32
  mut queue : @buffer.SegmentedBuf
  readable : @async.Cond
  writable : @async.Cond
  mut reader_closed : Bool
  mut writer_closed : Bool
}

///|
fn Direction::new(limit : Int32) -> Direction {
  {
    limit,
    queue: @buffer.SegmentedBuf::new(),
    readable: @async.Cond(),
    writable: @async.Cond(),
    reader_closed: false,
    writer_closed: false,
  }
}

///|
struct AsyncDuplexStream {
  rx : Direction
  tx : Direction
}

///|
/// Create a pair of connected endpoints. Each side can queue at most
/// capacity bytes. A write may accept a short prefix before backpressure.
///
/// ```mbt check
/// async test {
///   let (a, b) = @async_io.duplex(capacity=3)
///   @async_io.write_all(a, b"abc")
///   @async_io.AsyncWrite::shutdown(a)
///   assert_eq(@async_io.read_to_end(b), b"abc")
///   @async_io.write_all(b, b"ok")
///   assert_eq(a.read_shared().to_bytes(), b"ok")
/// }
/// ```
pub fn duplex(
  capacity~ : Int32 = @io.DEFAULT_CAPACITY,
) -> (AsyncDuplexStream, AsyncDuplexStream) raise @io.IoError {
  guard capacity > 0 else { raise @io.io_error(InvalidInput, "duplex") }
  let a = Direction::new(capacity)
  let b = Direction::new(capacity)
  ({ rx: a, tx: b, }, { rx: b, tx: a, })
}

///|
pub fn AsyncDuplexStream::capacity(self : AsyncDuplexStream) -> Int32 {
  self.tx.limit
}

///|
fn Direction::poll_input(
  self : Direction,
  max_len : Int32,
) -> @buffer.SharedBytes? raise @io.IoError {
  guard max_len >= 0 else { raise @io.io_error(InvalidInput, "duplex.read") }
  if max_len == 0 || self.reader_closed {
    return Some(@buffer.SharedBytes::new())
  }
  if !self.queue.has_remaining() {
    return if self.writer_closed {
      Some(@buffer.SharedBytes::new())
    } else {
      None
    }
  }
  let n = self.queue.chunk().len().min(max_len)
  let part = try! self.queue.copy_to_bytes(n)
  self.writable.broadcast()
  Some(part)
}

///|
pub async fn AsyncDuplexStream::read_shared(
  self : AsyncDuplexStream,
  max_len~ : Int32 = 0x7fffffff,
) -> @buffer.SharedBytes {
  for ;; {
    if self.rx.poll_input(max_len) is Some(bytes) {
      return bytes
    }
    self.rx.readable.wait()
  }
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn poll_read_shared(
  self,
  max_len~,
) {
  self.rx.poll_input(max_len)
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn try_read_shared(self, max_len~) {
  Some(self.read_shared(max_len~))
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn poll_read(
  self,
  dst,
  offset~,
  max_len~,
) {
  @io.check_range(dst.length(), offset, max_len, "duplex.read")
  guard self.rx.poll_input(max_len) is Some(bytes) else { return None }
  dst.blit_from_bytesview(offset, bytes.as_bytes_view())
  Some(bytes.len())
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  @io.check_range(dst.length(), offset, max_len, "duplex.read")
  let bytes = self.read_shared(max_len~)
  dst.blit_from_bytesview(offset, bytes.as_bytes_view())
  bytes.len()
}

///|
fn Direction::poll_output(
  self : Direction,
  data : Chunk,
) -> Int32? raise @io.IoError {
  if self.writer_closed {
    raise @io.io_error(Closed, "duplex.write")
  }
  if self.reader_closed {
    raise @io.io_error(BrokenPipe, "duplex.write")
  }
  if data.len() == 0 {
    return Some(0)
  }
  let n = data.len().min(self.limit - self.queue.remaining())
  if n == 0 {
    return None
  }
  let accepted = match data {
    Borrowed(view) => @buffer.SharedBytes::copy_from_bytes(view[:n])
    Shared(view) => @buffer.SharedBytes::from_bytes(view[:n])
  }
  try! self.queue.push(accepted)
  self.readable.broadcast()
  Some(n)
}

///|
async fn Direction::send(self : Direction, data : Chunk) -> Int32 {
  for ;; {
    if self.poll_output(data) is Some(n) {
      return n
    }
    self.writable.wait()
  }
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn is_write_cancel_safe(_) {
  true
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn poll_write(
  self,
  src,
  offset~,
  len~,
) {
  @io.check_range(src.length(), offset, len, "duplex.write")
  self.tx.poll_output(Borrowed(src[offset:offset + len]))
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn write(
  self,
  src,
  offset~,
  len~,
) {
  @io.check_range(src.length(), offset, len, "duplex.write")
  self.tx.send(Borrowed(src[offset:offset + len]))
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn poll_write_shared(self, src) {
  self.tx.poll_output(Shared(src.as_bytes_view()))
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn write_shared(self, src) {
  self.tx.send(Shared(src.as_bytes_view()))
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn flush(_) {
  ()
}

///|
fn Direction::finish(self : Direction) -> Unit {
  self.writer_closed = true
  self.readable.broadcast()
  self.writable.broadcast()
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn shutdown(self) {
  self.tx.finish()
}

///|
pub impl AsyncClose for AsyncDuplexStream with fn close(self) {
  self.tx.finish()
  if !self.rx.reader_closed {
    self.rx.reader_closed = true
    self.rx.queue = @buffer.SegmentedBuf::new()
    self.rx.readable.broadcast()
    self.rx.writable.broadcast()
  }
}

///|
pub impl AsyncClose for AsyncDuplexStream with fn is_closed(self) {
  self.rx.reader_closed && self.tx.writer_closed
}
