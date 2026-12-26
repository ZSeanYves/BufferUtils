///|
/// An in-memory asynchronous reader with seek support.
pub struct AsyncMemoryReader {
  data : @buffer.SharedBytes
  mut position : Int32
  mut closed : Bool
}

///|
pub fn AsyncMemoryReader::new(data : BytesView) -> AsyncMemoryReader {
  { data: @buffer.SharedBytes::from_bytes(data), position: 0, closed: false, }
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  self.read_now(destination, offset, max_len)
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn poll_read(
  self,
  destination,
  offset~,
  max_len~,
) {
  Some(self.read_now(destination, offset, max_len))
}

///|
fn AsyncMemoryReader::read_now(
  self : AsyncMemoryReader,
  destination : FixedArray[Byte],
  offset : Int32,
  max_len : Int32,
) -> Int32 raise @syncio.IoError {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async memory read")
  }
  if offset < 0 || max_len < 0 || offset > destination.length() - max_len {
    raise @syncio.io_error(@syncio.InvalidInput, "async memory read")
  }
  let count = Int32::min(max_len, self.data.len() - self.position)
  destination.blit_from_bytesview(
    offset,
    self.data.as_bytes_view()[self.position:self.position + count],
  )
  self.position += count
  count
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn try_read_shared(self, max_len~) {
  AsyncRead::poll_read_shared(self, max_len~)
}

///|
pub impl AsyncRead for AsyncMemoryReader with fn poll_read_shared(
  self,
  max_len~,
) {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async memory read")
  }
  if max_len < 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async memory read")
  }
  let count = Int32::min(max_len, self.data.len() - self.position)
  let chunk = self.data.slice(self.position, self.position + count)
  self.position += count
  Some(chunk)
}

///|
pub impl AsyncSeek for AsyncMemoryReader with fn seek(self, from) {
  let target = match from {
    Start(offset) => offset
    Current(offset) => self.position.to_int64() + offset
    End(offset) => self.data.len().to_int64() + offset
  }
  if target < 0L || target > self.data.len().to_int64() {
    raise @syncio.io_error(@syncio.InvalidInput, "async memory seek")
  }
  self.position = target.to_int()
  target
}

///|
pub impl AsyncClose for AsyncMemoryReader with fn close(self) {
  self.closed = true
}

///|
pub impl AsyncClose for AsyncMemoryReader with fn is_closed(self) {
  self.closed
}

///|
/// An in-memory asynchronous sink useful for tests and adapters.
pub struct AsyncMemoryWriter {
  data : @buffer.BytesMut
  mut closed : Bool
}

///|
pub fn AsyncMemoryWriter::new() -> AsyncMemoryWriter {
  let data = @buffer.BytesMut::new() catch {
    _ => abort("zero-capacity AsyncMemoryWriter construction failed")
  }
  { data, closed: false, }
}

///|
/// Return the bytes accepted by this writer as an owned value.
pub fn AsyncMemoryWriter::to_bytes(self : AsyncMemoryWriter) -> Bytes {
  self.to_shared_bytes().to_bytes()
}

///|
pub fn AsyncMemoryWriter::to_shared_bytes(
  self : AsyncMemoryWriter,
) -> @buffer.SharedBytes {
  self.data.freeze()
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn poll_write_shared(
  self,
  source,
) {
  Some(self.append_shared(source))
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn write_shared(self, source) {
  self.append_shared(source)
}

///|
fn AsyncMemoryWriter::append_shared(
  self : AsyncMemoryWriter,
  source : @buffer.SharedBytes,
) -> Int32 raise @syncio.IoError {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async memory write")
  }
  self.data.put_bytes(source) catch {
    _ => raise @syncio.io_error(@syncio.Unsupported, "async memory write")
  }
  source.len()
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn write(
  self,
  source,
  offset~,
  len~,
) {
  self.append(source, offset, len)
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn poll_write(
  self,
  source,
  offset~,
  len~,
) {
  Some(self.append(source, offset, len))
}

///|
fn AsyncMemoryWriter::append(
  self : AsyncMemoryWriter,
  source : Bytes,
  offset : Int32,
  len : Int32,
) -> Int32 raise @syncio.IoError {
  if self.closed {
    raise @syncio.io_error(@syncio.Closed, "async memory write")
  }
  if offset < 0 || len < 0 || offset > source.length() - len {
    raise @syncio.io_error(@syncio.InvalidInput, "async memory write")
  }
  self.data.put_bytes_view(source[offset:offset + len]) catch {
    error =>
      raise @syncio.io_error(
        @syncio.Backend,
        "async memory write",
        message=@debug.render(Repr(error)),
      )
  }
  len
}

///|
pub impl AsyncWrite for AsyncMemoryWriter with fn flush(_self) {
  ()
}

///|
pub impl AsyncClose for AsyncMemoryWriter with fn close(self) {
  self.closed = true
}

///|
pub impl AsyncClose for AsyncMemoryWriter with fn is_closed(self) {
  self.closed
}

///|
/// Reuse an empty backing when a queue drains. Retaining a zero-length suffix
/// of the last chunk would keep its whole payload alive.
let empty_chunk : @buffer.SharedBytes = @buffer.SharedBytes::new()

///|
/// One endpoint of a bounded in-memory full-duplex byte stream.
pub struct AsyncDuplexStream {
  incoming : @aqueue.Queue[@buffer.SharedBytes]
  outgoing : @aqueue.Queue[@buffer.SharedBytes]
  capacity : Int32
  mut pending : @buffer.SharedBytes
  mut read_closed : Bool
  mut write_closed : Bool
}

///|
/// Create connected in-memory duplex endpoints with bounded backpressure.
pub fn duplex(
  capacity~ : Int32 = 8192,
) -> (AsyncDuplexStream, AsyncDuplexStream) raise @syncio.IoError {
  if capacity <= 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async duplex")
  }
  let left_to_right : @aqueue.Queue[@buffer.SharedBytes] = @aqueue.Queue(
    kind=@aqueue.Blocking(1),
  )
  let right_to_left : @aqueue.Queue[@buffer.SharedBytes] = @aqueue.Queue(
    kind=@aqueue.Blocking(1),
  )
  (
    {
      incoming: right_to_left,
      outgoing: left_to_right,
      capacity,
      pending: empty_chunk,
      read_closed: false,
      write_closed: false,
    },
    {
      incoming: left_to_right,
      outgoing: right_to_left,
      capacity,
      pending: empty_chunk,
      read_closed: false,
      write_closed: false,
    },
  )
}

///|
pub fn AsyncDuplexStream::capacity(self : AsyncDuplexStream) -> Int32 {
  self.capacity
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn read(
  self,
  destination,
  offset~ = 0,
  max_len~ = destination.length() - offset,
) {
  if offset < 0 || max_len < 0 || offset > destination.length() - max_len {
    raise @syncio.io_error(@syncio.InvalidInput, "async duplex read")
  }
  let chunk = self.read_shared(max_len~)
  destination.blit_from_bytesview(offset, chunk.as_bytes_view())
  chunk.len()
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn try_read_shared(self, max_len~) {
  Some(self.read_shared(max_len~))
}

///|
pub impl AsyncRead for AsyncDuplexStream with fn poll_read_shared(
  self,
  max_len~,
) {
  if max_len < 0 {
    raise @syncio.io_error(@syncio.InvalidInput, "async duplex read")
  }
  if max_len == 0 || self.read_closed {
    return Some(empty_chunk)
  }
  if self.pending.is_empty() {
    let queued = self.incoming.try_get() catch {
      @aqueue.QueueAlreadyClosed => {
        self.read_closed = true
        return Some(empty_chunk)
      }
      error => raise error
    }
    guard queued is Some(chunk) else { return None }
    self.pending = chunk
  }
  Some(self.take_pending(max_len))
}

///|
/// Receive an immutable range without copying the queued payload.
pub async fn AsyncDuplexStream::read_shared(
  self : AsyncDuplexStream,
  max_len~ : Int32 = 2147483647,
) -> @buffer.SharedBytes {
  if AsyncRead::poll_read_shared(self, max_len~) is Some(chunk) {
    return chunk
  }
  self.pending = self.incoming.get() catch {
    @aqueue.QueueAlreadyClosed => {
      self.read_closed = true
      return empty_chunk
    }
    error => raise error
  }
  self.take_pending(max_len)
}

///|
fn AsyncDuplexStream::take_pending(
  self : AsyncDuplexStream,
  max_len : Int32,
) -> @buffer.SharedBytes raise @buffer.BufferError {
  let chunk = self.pending
  if chunk.len() <= max_len {
    self.pending = empty_chunk
    return chunk
  }
  self.pending = chunk.suffix(max_len)
  chunk.prefix(max_len)
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn write(
  self,
  source,
  offset~,
  len~,
) {
  if self.write_closed {
    raise @syncio.io_error(@syncio.Closed, "async duplex write")
  }
  if offset < 0 || len < 0 || offset > source.length() - len {
    raise @syncio.io_error(@syncio.InvalidInput, "async duplex write")
  }
  if len == 0 {
    return 0
  }
  let count = Int32::min(len, self.capacity)
  // Full BytesView::to_owned() may return the input. A producer such as
  // copy() can reuse that array as soon as this write completes.
  let queued = source[offset:offset + count].to_fixedarray()
  self.enqueue(@buffer.SharedBytes::unsafe_adopt_fixed_array(queued, 0, count))
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn poll_write_shared(
  self,
  source,
) {
  let chunk = self.write_prefix(source)
  if chunk.is_empty() {
    return Some(0)
  }
  let accepted = self.outgoing.try_put(chunk) catch {
    @aqueue.QueueAlreadyClosed =>
      raise @syncio.io_error(@syncio.BrokenPipe, "async duplex write")
    error => raise error
  }
  if accepted {
    Some(chunk.len())
  } else {
    None
  }
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn write_shared(self, source) {
  let chunk = self.write_prefix(source)
  if chunk.is_empty() {
    return 0
  }
  self.enqueue(chunk)
}

///|
fn AsyncDuplexStream::write_prefix(
  self : AsyncDuplexStream,
  source : @buffer.SharedBytes,
) -> @buffer.SharedBytes raise {
  if self.write_closed {
    raise @syncio.io_error(@syncio.Closed, "async duplex write")
  }
  source.prefix(Int32::min(self.capacity, source.len()))
}

///|
async fn AsyncDuplexStream::enqueue(
  self : AsyncDuplexStream,
  data : @buffer.SharedBytes,
) -> Int32 {
  self.outgoing.put(data) catch {
    @aqueue.QueueAlreadyClosed =>
      raise @syncio.io_error(@syncio.BrokenPipe, "async duplex write")
    error => raise error
  }
  data.len()
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn flush(_self) {
  ()
}

///|
pub impl AsyncWrite for AsyncDuplexStream with fn shutdown(self) {
  if !self.write_closed {
    self.outgoing.close()
    self.write_closed = true
  }
}

///|
pub impl AsyncClose for AsyncDuplexStream with fn close(self) {
  if !self.write_closed {
    self.outgoing.close()
    self.write_closed = true
  }
  if !self.read_closed {
    self.incoming.close()
    self.read_closed = true
  }
}

///|
pub impl AsyncClose for AsyncDuplexStream with fn is_closed(self) {
  self.read_closed && self.write_closed
}
