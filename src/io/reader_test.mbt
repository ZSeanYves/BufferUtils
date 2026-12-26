///|
test "peek spans short reads without moving the logical position" {
  let input = @io.MemoryReader::new(b"1234567", max_chunk=1)
  let r = @io.BufReader::new(input, capacity=4)
  assert_eq(r.peek(0), [])
  assert_eq(input.remaining(), 7)
  assert_eq(r.peek(4), [b'1', b'2', b'3', b'4'])
  @io.BufRead::consume(r, 2)
  r.seek_relative(-1)
  assert_eq(@io.Seek::stream_position(r), 1L)
  assert_eq(r.peek(4), [b'2', b'3', b'4', b'5'])
  assert_eq(@io.Seek::stream_position(r), 1L)
  assert_eq(failure(() => r.peek(5)).kind(), InvalidInput)
  assert_eq(
    failure(() => @io.Seek::seek(r, Current(-9223372036854775808L))).kind(),
    InvalidInput,
  )
  assert_eq(failure(() => @io.Seek::seek(r, End(1))).kind(), InvalidInput)
  assert_eq(r.buffered_len(), 4)
  r.seek_relative(5)
  assert_eq(r.peek(4), [b'7'])
  let (inner, remaining) = r.into_shared_parts()
  assert_eq(inner.remaining(), 0)
  @io.Seek::rewind(r)
  assert_eq(r.peek(4), [b'1', b'2', b'3', b'4'])
  assert_eq(remaining.to_bytes(), b"7")
  let (source, rest) = r.into_parts()
  assert_eq(rest, b"1234")
  assert_eq(source.remaining(), 3)
  assert_eq(r.get_mut().remaining(), r.get_ref().remaining())
  assert_eq(r.into_inner().remaining(), 3)
}

///|
test "delimiters split code points, CRLF and empty records at every capacity" {
  for capacity in 1..<=12 {
    let raw = b"\nA\r\n\xe6\x9c\x88\n\xff\nx\r"
    let lines = @io.BufReader::new(@io.MemoryReader::new(raw), capacity~).lines()
    assert_eq(lines.next(), Some(""))
    assert_eq(lines.next(), Some("A"))
    assert_eq(lines.next(), Some("月"))
    assert_eq(failure(() => lines.next()).kind(), InvalidData)
    assert_eq(lines.next(), Some("x\r"))
    assert_eq(lines.next(), None)
    assert_false(@io.BufRead::has_data_left(lines.into_inner()))
    let chunks = @io.BufReader::new(
      @io.MemoryReader::new(b",a,,bc,"),
      capacity~,
    ).split(b',')
    for part in [b"", b"a", b"", b"bc"] {
      assert_eq(chunks.next(), Some(part))
    }
    assert_eq(chunks.next(), None)
    assert_eq(chunks.into_inner().buffered_len(), 0)
  }
  let r = @io.MemoryReader::new(b"abc|raw\r\ntail", max_chunk=2)
  assert_eq(@io.BufRead::skip_until(r, b'|'), 4)
  let dst = StringBuilder()
  assert_eq(@io.BufRead::read_line(r, dst), 5)
  assert_eq(dst.to_string(), "raw\r\n")
  assert_eq(@io.BufRead::skip_until(r, b'!'), 4)
  assert_eq(
    failure(() => @io.read_to_string(@io.MemoryReader::new(b"\xff"))).kind(),
    InvalidData,
  )
  assert_eq(
    failure(() => @io.BufRead::read_line(@io.MemoryReader::new(b"\xff"), dst)).kind(),
    InvalidData,
  )
}

///|
test "cursor holes, overwrites, empty transfers and overflowing offsets" {
  let c = @io.Cursor::new([1, 2, 3])
  let w = @io.BufWriter::new(c, capacity=4)
  @io.write_all_bytes(w, b"a")
  assert_eq(@io.Seek::stream_position(w), 1L)
  assert_eq(@io.Seek::seek(w, End(2L)), 5L)
  @io.write_all_bytes(w, b"z")
  @io.Seek::rewind(w)
  assert_eq(c.to_bytes(), b"a\x02\x03\x00\x00z")
  assert_eq(@io.BufRead::fill_buf(c).length(), 6)
  @io.BufRead::consume(c, 2)
  assert_eq(@io.Seek::seek(c, Current(-1)), 1L)
  let out : Array[Byte] = []
  assert_eq(@io.read_to_end(c, out), 5)
  assert_eq(out, [2, 3, 0, 0, b'z'])
  assert_eq(
    failure(() => @io.Seek::seek(c, End(0x7fffffffffffffffL))).kind(),
    InvalidInput,
  )
  assert_eq(@io.Seek::seek(c, Start(0x7fffffffL)), 0x7fffffffL)
  assert_eq(@io.Write::write(c, b"", 0, 0), 0)
  assert_eq(failure(() => @io.write_all_bytes(c, b"x")).kind(), InvalidInput)
  assert_eq(@io.Read::read(c, FixedArray::make(1, b'_'), 0, 1), 0)
  assert_eq(c.position(), 0x7fffffffL)
}

///|
test "ownership handoff and repeated growth on a source without shared reads" {
  for n in 0..<=35 {
    let bytes = Bytes::makei(n, i => i.to_byte())
    let cursor = @io.Cursor::new(bytes.to_array())
    let result = @io.read_to_shared_bytes(cursor, initial_capacity=1)
    assert_eq(result.to_bytes(), bytes)
    assert_eq(cursor.position(), n.to_int64())
  }
  let source = @buffer.SharedBytes::from_bytes(b"keep")
  let r = @io.MemoryReader::from_shared(source, max_chunk=1)
  assert_eq(@io.read_to_shared_bytes(r), source)
  assert_eq(r.remaining(), 0)
  let interrupted = script([Count(1), Fault(Interrupted, 0), Count(1), Count(0)])
  assert_eq(
    @io.read_to_shared_bytes(interrupted, initial_capacity=1).to_bytes(),
    b"\x00\x01",
  )
  let failed = script([Count(3), Fault(Backend, 0)])
  let dst = [b'_']
  assert_eq(failure(() => @io.read_to_end(failed, dst)).progress(), 3)
  assert_eq(dst, [b'_', 0, 1, 2])
}

///|
impl BufRead for Script with fn fill_buf(self) {
  let n = self.step(self.output.length() - self.next)
  self.output[self.next:self.next + n]
}

///|
impl BufRead for Script with fn consume(self, n) {
  ignore(self.step(n))
  self.next += n
}

///|
test "failed consumption rolls back the tentative part of a record" {
  let input = script([Count(2), Count(2), Count(1), Fault(Backend, 0)])
  input.output.append(b"ab|".to_array())
  let dst = [b'+']
  let error = failure(() => @io.BufRead::read_until(input, b'|', dst))
  assert_eq((error.kind(), error.progress()), (Backend, 2L))
  assert_eq(Bytes::from_array(dst), b"+ab")
  assert_eq(@io.BufRead::read_until(input, b'|', dst), 1)
  assert_eq(Bytes::from_array(dst), b"+ab|")
  let input = script([Count(1), Count(1), Fault(TimedOut, 0)])
  input.output.append(b"12".to_array())
  assert_eq(failure(() => @io.BufRead::skip_until(input, b'|')).progress(), 1L)
  assert_eq(@io.BufRead::skip_until(input, b'|'), 1)
}

///|
test "a backwards external seek cannot underflow the logical reader position" {
  let reader = @io.BufReader::new(@io.MemoryReader::new(b"0123"))
  assert_eq(reader.peek(1), [b'0'])
  @io.Seek::rewind(reader.get_mut())
  assert_eq(
    failure(() => @io.Seek::stream_position(reader)).kind(),
    ContractViolation,
  )
  @io.Seek::rewind(reader)
  assert_eq(@io.Seek::stream_position(reader), 0L)
}
