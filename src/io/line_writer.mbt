///|
/// Drain complete lines and keep at most one buffer of partial data.
/// If draining fails after accepting input, report that prefix first.
/// Retry the pending suffix with flush, or recover it with into_parts.
struct LineWriter[W] {
  writer : BufWriter[W]
  mut failure : IoError?
}

///|
pub fn[W] LineWriter::new(inner : W) -> LineWriter[W] {
  { writer: try! BufWriter::new(inner), failure: None, }
}

///|
pub fn[W] LineWriter::into_parts(self : LineWriter[W]) -> (W, Bytes) {
  let (inner, pending) = try! self.writer.into_parts()
  (inner, pending.to_bytes())
}

///|
pub impl[W : Write] Write for LineWriter[W] with fn write(
  self,
  src,
  offset,
  len,
) {
  check_range(src.length(), offset, len, "LineWriter.write")
  if self.failure is Some(e) {
    raise e.with_progress(0)
  }
  guard src[offset:offset + len].rev_find(b"\n") is Some(last) else {
    return Write::write(self.writer, src, offset, len)
  }
  let prefix = last + 1
  let n = Write::write(self.writer, src, offset, prefix)
  if n != prefix {
    return n
  }
  self.writer.drain() catch {
    e => {
      self.failure = Some(e)
      return n
    }
  }
  // A second direct write could fail after we committed the prefix. Only
  // buffer a small tail here. Let the next call handle a large one.
  let tail = len - prefix
  if tail >= self.writer.capacity() {
    return n
  }
  self.writer.buf.append(src, offset + prefix, tail)
  len
}

///|
pub impl[W : Write] Write for LineWriter[W] with fn flush(self) {
  Write::flush(self.writer)
  self.failure = None
}
