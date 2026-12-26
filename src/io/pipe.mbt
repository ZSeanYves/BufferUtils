///|
/// An unbounded synchronous pipe. Empty reads return zero and can be
/// retried after another write. For blocking backpressure use async duplex.
struct MemoryPipe {
  mut queue : @buffer.SegmentedBuf
  mut reader_closed : Bool
  mut writer_closed : Bool
}

///|
struct MemoryPipeReader(MemoryPipe)

///|
struct MemoryPipeWriter(MemoryPipe)

///|
pub fn MemoryPipe::new() -> (MemoryPipeReader, MemoryPipeWriter) {
  let pipe : MemoryPipe = {
    queue: @buffer.SegmentedBuf::new(),
    reader_closed: false,
    writer_closed: false,
  }
  (MemoryPipeReader(pipe), MemoryPipeWriter(pipe))
}

///|
pub impl Close for MemoryPipeReader with fn close(self) {
  if !self.0.reader_closed {
    self.0.reader_closed = true
    self.0.queue = @buffer.SegmentedBuf::new()
  }
}

///|
pub impl Close for MemoryPipeReader with fn is_closed(self) {
  self.0.reader_closed
}

///|
pub impl Close for MemoryPipeWriter with fn close(self) {
  self.0.writer_closed = true
}

///|
pub impl Close for MemoryPipeWriter with fn is_closed(self) {
  self.0.writer_closed
}

///|
pub impl Read for MemoryPipeReader with fn read(self, dst, offset, len) {
  if self.0.reader_closed {
    raise io_error(Closed, "pipe.read")
  }
  check_range(dst.length(), offset, len, "pipe.read")
  self.0.queue.copy_to(dst.mut_view(start=offset, end=offset + len))
}

///|
pub impl BufRead for MemoryPipeReader with fn fill_buf(self) {
  if self.0.reader_closed {
    raise io_error(Closed, "pipe.fill_buf")
  }
  self.0.queue.chunk().view()
}

///|
pub impl Read for MemoryPipeReader with fn try_read_shared(self, len) {
  if self.0.reader_closed {
    raise io_error(Closed, "pipe.read")
  }
  guard len >= 0 else { raise io_error(InvalidInput, "pipe.read") }
  let queue = self.0.queue
  Some(try! queue.copy_to_bytes(len.min(queue.chunk().len())))
}

///|
pub impl Read for MemoryPipeReader with fn take_remaining_shared(self) {
  if self.0.reader_closed {
    raise io_error(Closed, "pipe.read")
  }
  let queue = self.0.queue
  Some(try! queue.copy_to_bytes(queue.remaining()))
}

///|
pub impl BufRead for MemoryPipeReader with fn consume(self, n) {
  if self.0.reader_closed {
    raise io_error(Closed, "pipe.consume")
  }
  self.0.queue.advance(n) catch {
    _ => raise io_error(InvalidInput, "pipe.consume")
  }
}

///|
pub impl Write for MemoryPipeWriter with fn write(self, src, offset, len) {
  check_range(src.length(), offset, len, "pipe.write")
  let copy = @buffer.SharedBytes::copy_from_bytes(src[offset:offset + len])
  Write::write_shared(self, copy)
}

///|
pub impl Write for MemoryPipeWriter with fn write_shared(self, src) {
  if self.0.writer_closed {
    raise io_error(Closed, "pipe.write")
  }
  if self.0.reader_closed {
    raise io_error(BrokenPipe, "pipe.write")
  }
  self.0.queue.push(src) catch {
    _ => raise io_error(OutOfMemory, "pipe.write")
  }
  src.len()
}

///|
pub impl Write for MemoryPipeWriter with fn flush(self) {
  if self.0.writer_closed {
    raise io_error(Closed, "pipe.flush")
  }
}
