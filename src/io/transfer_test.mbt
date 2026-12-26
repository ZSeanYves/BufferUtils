///|
fn[T] failure(f : () -> T raise @io.IoError) -> @io.IoError raise {
  try f() catch {
    e => e
  } noraise {
    _ => fail("expected an I/O error")
  }
}

///|
/// Each operation consumes one scripted result. A successful result is
/// intentionally allowed to violate the count contract.
priv enum Step {
  Count(Int32)
  Fault(@io.IoErrorKind, Int64)
}

///|
priv struct Script {
  steps : Array[Step]
  output : Array[Byte]
  mut index : Int32
  mut next : Int32
  mut flushed : Int32
}

///|
fn script(steps : Array[Step]) -> Script {
  { steps, output: [], index: 0, next: 0, flushed: 0, }
}

///|
fn Script::step(self : Script, len : Int32) -> Int32 raise @io.IoError {
  let i = self.index
  self.index += 1
  match self.steps.get(i) {
    None => len
    Some(Count(n)) => n
    Some(Fault(kind, n)) => raise @io.io_error(kind, "test backend", progress=n)
  }
}

///|
impl Read for Script with fn read(self, dst, offset, len) {
  let n = self.step(len)
  if n >= 0 && n <= len {
    for i in 0..<n {
      dst[offset + i] = (self.next + i).to_byte()
    }
    self.next += n
  }
  n
}

///|
impl Write for Script with fn write(self, src, offset, len) {
  let n = self.step(len)
  if n >= 0 && n <= len {
    for b in src[offset:offset + n] {
      self.output.push(b)
    }
  }
  n
}

///|
impl Write for Script with fn flush(self) {
  self.flushed += 1
}

///|
test "exact transfers retry only zero-progress interruptions" {
  let input = script([Count(2), Fault(Interrupted, 0), Count(1), Count(0)])
  let dst = FixedArray::make(8, b'_')
  let eof = failure(() => @io.read_exact_fixed(input, dst, 2, 4))
  assert_eq(eof.kind(), UnexpectedEof)
  assert_eq(eof.progress(), 3L)
  assert_eq(dst[:], [b'_', b'_', 0, 1, 2, b'_', b'_', b'_'])
  let invalid = script([Count(1), Fault(Interrupted, 1)])
  let err = failure(() => @io.write_all_bytes(invalid, b"abc"))
  assert_eq(err.kind(), ContractViolation)
  assert_eq(err.progress(), 1L)
  assert_eq(invalid.output, [b'a'])
  let zero = script([Count(2), Count(0)])
  let stuck = failure(() => @io.Write::write_all(zero, [1, 2, 3]))
  assert_eq(stuck.kind(), WriteZero)
  assert_eq(stuck.progress(), 2L)
  let short = script([Count(1), Fault(Interrupted, 0), Count(2)])
  @io.write_all_shared(
    short,
    @buffer.SharedBytes::from_bytes(b"012345"[1:]),
    offset=1,
    len=3,
  )
  assert_eq(short.output, [b'2', b'3', b'4'])
  assert_eq(
    failure(() => @io.write_all_bytes(short, b"abc", offset=1, len=0x7fffffff)).kind(),
    InvalidInput,
  )
  assert_eq(short.index, 3)
}

///|
test "backend violations are detected before cursors or buffers are advanced" {
  let bad = script([Count(-1), Count(3)])
  let reader = @io.BufReader::new(bad, capacity=2)
  assert_eq(
    failure(() => @io.BufRead::fill_buf(reader)).kind(),
    ContractViolation,
  )
  assert_eq(reader.buffered_len(), 0)
  assert_eq(failure(() => reader.peek(1)).kind(), ContractViolation)
  assert_eq(reader.buffered_len(), 0)
  let w = @io.BufWriter::new(script([Count(1), Count(99)]), capacity=6)
  @io.write_all_bytes(w, b"abcde")
  let err = failure(() => @io.Write::flush(w))
  assert_eq(err.kind(), ContractViolation)
  assert_eq(err.progress(), 1L)
  assert_eq(w.buffer(), [b'b', b'c', b'd', b'e'])
  @io.Write::flush(w)
  assert_eq(Bytes::from_array(w.get_ref().output), b"abcde")
}

///|
test "failure draining a prior write accepts none of the new request" {
  let sink = script([
    Count(1),
    Fault(Backend, 0),
    Fault(Interrupted, 0),
    Count(2),
  ])
  let writer = @io.BufWriter::new(sink, capacity=4)
  @io.write_all_bytes(writer, b"abc")
  let err = failure(() => @io.write_all_bytes(writer, b"def"))
  assert_eq(err.kind(), Backend)
  assert_eq(err.progress(), 0L)
  assert_eq(writer.buffer(), [b'b', b'c'])
  @io.write_all_bytes(writer, b"def")
  assert_true(writer.finish() is Ok(_))
  assert_eq(Bytes::from_array(sink.output), b"abcdef")
  assert_eq(sink.flushed, 1)
  let another = @io.BufWriter::new(
    script([Count(2), Fault(StorageFull, 0)]),
    capacity=10,
  )
  @io.write_all_bytes(another, b"abcde")
  guard another.finish() is Err(reason) else {
    fail("finish must preserve the suffix")
  }
  assert_eq(reason.error().kind(), StorageFull)
  let (_, pending) = reason.into_inner().into_parts()
  @io.write_all_bytes(another, b"new")
  assert_eq(pending.to_bytes(), b"cde")
}

///|
test "streaming copy preserves shared offsets and counts only accepted bytes" {
  let backing = b"prefix/payload/suffix"
  let range = @buffer.SharedBytes::from_bytes(backing[7:14])
  let (a, b) = range.split_at(3).into_parts()
  let src = @io.Chain::new(
    @io.MemoryReader::from_shared(a),
    @io.MemoryReader::from_shared(b),
  )
  let limited = @io.Take::new(src, 6)
  let dst = @io.MemoryWriter::new(max_chunk=1)
  assert_eq(@io.copy(limited, dst, buffer_size=3), 6L)
  assert_eq(limited.remaining(), 0L)
  let bytes = dst.to_shared_bytes()
  assert_true(physical_equal(bytes.as_bytes_view().data(), backing))
  assert_eq(bytes.to_bytes(), b"payloa")
  let (_, tail) = limited.into_inner().into_parts()
  assert_eq(@io.read_to_string(tail), "d")
  let reader = script([Count(4), Fault(Interrupted, 0), Count(3), Count(0)])
  let writer = script([Count(4), Count(2), Fault(BrokenPipe, 0)])
  let err = failure(() => @io.copy(reader, writer, buffer_size=4))
  assert_eq(err.progress(), 6L)
  assert_eq(err.kind(), BrokenPipe)
  assert_eq(writer.output, [0, 1, 2, 3, 4, 5])
  assert_eq(writer.flushed, 0)
  assert_eq(
    failure(() => @io.copy(reader, writer, buffer_size=0)).kind(),
    InvalidInput,
  )
}

///|
test "scatter and gather skip empty views and preserve cumulative progress" {
  let r = @io.MemoryReader::new(b"wxyz", max_chunk=2)
  let dst = FixedArray::make(6, b'-')
  let first = @io.IoSliceMut::new(dst, 0, 0)
  let second = @io.IoSliceMut::new(dst, 1, 4)
  assert_false(@io.Read::is_read_vectored(r))
  assert_eq(@io.Read::read_vectored(r, [first, second]), 2)
  let err = failure(() => {
    @io.read_exact_vectored(r, [
      dst.mut_view(start=3, end=4),
      dst.mut_view(start=4),
    ])
  })
  assert_eq(err.progress(), 2L)
  assert_eq(dst[:], [b'-', b'w', b'x', b'y', b'z', b'-'])
  let w = script([Count(2), Count(1), Count(1), Fault(TimedOut, 0)])
  let parts = [@io.IoSlice::new(b"", 0, 0), @io.IoSlice::new(b"xyzw", 1, 2)]
  assert_false(@io.Write::is_write_vectored(w))
  assert_eq(@io.Write::write_vectored(w, parts), 2)
  let err = failure(() => @io.write_all_vectored(w, [[1], [2, 3]]))
  assert_eq(err.progress(), 2L)
  assert_eq(w.output, [b'y', b'z', 1, 2])
  assert_eq(@io.Write::write_vectored(w, []), 0)
  assert_eq(@io.Read::read_vectored(r, [first]), 0)
  assert_eq(failure(() => @io.IoSlice::new(b"", 1, -1)).kind(), InvalidInput)
  assert_eq(failure(() => @io.IoSliceMut::new(dst, -1, 2)).kind(), InvalidInput)
}

///|
test "an operation retains diagnostics while progress saturates" {
  let e = @io.io_error(
    PermissionDenied,
    "open",
    path="no",
    raw_code=13,
    context="tmp",
    message="denied",
    progress=3,
  )
  let extra = e.add_progress(0x7fffffffffffffffL)
  assert_eq(extra.progress(), 0x7fffffffffffffffL)
  assert_eq(extra.path(), "no")
  assert_eq(extra.raw_code(), 13)
  assert_eq(extra.message(), "denied")
  assert_eq(extra.context(), "tmp")
  assert_eq(extra.operation(), "open")
}

///|
test "the large tail of a complete line retries from the first uncommitted byte" {
  let backend = script([Count(2), Fault(Interrupted, 0)])
  let w = @io.LineWriter::new(backend)
  let bytes = b"x\n" + Bytes::make(@io.DEFAULT_CAPACITY, b'z')
  let n = @io.Write::write(w, bytes, 0, bytes.length())
  assert_eq(n, 2)
  @io.write_all_bytes(w, bytes, offset=n)
  @io.Write::flush(w)
  assert_eq(backend.index, 3)
  assert_eq(Bytes::from_array(backend.output), bytes)
}

///|
test "array adapters check short results and zero-size views before copying" {
  let dst = Array::make(5, b'_')
  let input = script([Count(2), Count(8)])
  assert_eq(@io.Read::read_array(input, dst.mut_view(end=0)), 0)
  assert_eq(@io.Read::read_array(input, dst.mut_view(start=1)), 2)
  assert_eq(
    failure(() => @io.Read::read_array(input, dst.mut_view())).kind(),
    ContractViolation,
  )
  assert_eq(dst, [b'_', 0, 1, b'_', b'_'])
  let out = script([Count(1)])
  assert_eq(@io.Write::write_array(out, []), 0)
  assert_eq(@io.Write::write_array(out, dst[2:]), 1)
  assert_eq(@io.write_shared(out, @buffer.SharedBytes::new()), 0)
  assert_eq(out.output, [b'\x01'])
}

///|
test "shared copy counts the prefix accepted before a short-write error" {
  let input = @io.MemoryReader::new(b"abcd", max_chunk=2)
  let w = script([Count(2), Count(1), Fault(BrokenPipe, 0)])
  let e = failure(() => @io.copy(input, w))
  assert_eq((e.kind(), e.progress()), (BrokenPipe, 3L))
  assert_eq(Bytes::from_array(w.output), b"abc")
  let reader = @io.BufReader::new(
    script([Fault(Interrupted, 0), Count(2), Count(0)]),
  )
  let line = []
  assert_eq(@io.BufRead::read_until(reader, b'\n', line), 2)
  assert_eq(line, [b'\x00', b'\x01'])
}
