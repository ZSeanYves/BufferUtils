///|
test "limited and chained sources switch only after a positive-length EOF" {
  let limited = @io.Take::new(@io.Repeat::new(b'!'), 3L)
  let empty = @io.Empty::new()
  @io.BufRead::consume(empty, 0)
  assert_eq(@io.BufRead::fill_buf(empty), [])
  let chain = @io.Chain::new(
    limited,
    @io.Chain::new(empty, @io.MemoryReader::new(b"x")),
  )
  let dst = FixedArray::make(4, b'_')
  assert_eq(@io.Read::read(chain, dst, 0, 0), 0)
  assert_eq(limited.remaining(), 3L)
  let writer = @io.MemoryWriter::new()
  assert_eq(@io.copy(chain, writer, buffer_size=2), 4L)
  assert_eq(writer.to_bytes(), b"!!!x")
  assert_eq(limited.remaining(), 0L)
  assert_eq(failure(() => @io.Take::new(empty, -1L)).kind(), InvalidInput)
  assert_eq(
    failure(() => @io.BufReader::new(empty, capacity=0)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.BufWriter::new(writer, capacity=-1)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.MemoryReader::new(b"", max_chunk=0)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.MemoryWriter::new(max_chunk=-1)).kind(),
    InvalidInput,
  )
}

///|
test "bounded buffer adapters retain validated shared ranges" {
  let backing = b"--payload--"
  let src = @buffer.SharedBytes::from_bytes(backing[2:9])
  let r = @io.BufReaderAdapter::new(src.cursor())
  let target = @buffer.BytesMut::new(max_capacity=5)
  let w = @io.BufMutWriterAdapter::new(target)
  assert_eq(@io.BufRead::fill_buf(r), src.view())
  @io.BufRead::consume(r, 1)
  let dst = FixedArray::make(1, b'_')
  assert_eq(@io.Read::read(r, dst, 0, 1), 1)
  assert_eq(dst[0], b'a')
  assert_eq(@io.copy(r, w, buffer_size=2), 5L)
  assert_eq(w.get_ref().len(), 5)
  assert_eq(w.into_shared_bytes().to_bytes(), b"yload")
  assert_true(
    physical_equal(w.into_shared_bytes().as_bytes_view().data(), backing),
  )
  assert_eq(failure(() => @io.write_all_bytes(w, b"!")).kind(), WriteZero)
  assert_eq(failure(() => @io.write_shared(w, src)).kind(), WriteZero)
  assert_eq(failure(() => @io.BufRead::consume(r, 1)).kind(), InvalidInput)
  @io.Write::flush(w)
  assert_eq(w.into_inner(), target)
  assert_eq(r.into_inner().position(), 7)
  assert_eq(r.get_ref().remaining(), 0)
}

///|
test "in-memory pipe retains immutable chunks and copies borrowed ones" {
  let (r, w) = @io.MemoryPipe::new()
  assert_eq(@io.BufRead::fill_buf(r), [])
  let input = script([Count(2), Count(2), Count(1), Count(0)])
  assert_eq(@io.copy(input, w, buffer_size=2), 5)
  @io.write_all_shared(w, @buffer.SharedBytes::from_bytes(b"!"))
  @io.Write::flush(w)
  @io.Close::close(w)
  assert_true(@io.Close::is_closed(w))
  assert_eq(failure(() => @io.write_all_bytes(w, b"x")).kind(), Closed)
  @io.BufRead::consume(r, 1)
  assert_eq(@io.read_to_shared_bytes(r).to_bytes(), b"\x01\x02\x03\x04!")
  @io.Close::close(r)
  @io.Close::close(r)
  assert_true(@io.Close::is_closed(r))
  assert_eq(failure(() => @io.BufRead::fill_buf(r)).kind(), Closed)
  assert_eq(failure(() => @io.BufRead::consume(r, 0)).kind(), Closed)
  assert_eq(failure(() => @io.read_to_end(r, [])).kind(), Closed)
  let (r, w) = @io.MemoryPipe::new()
  @io.Close::close(r)
  assert_eq(failure(() => @io.write_all_bytes(w, b"x")).kind(), BrokenPipe)
}

///|
test "line buffering retains a failed suffix and bounds delimiter-free writes" {
  let inner = script([Count(2), Fault(Backend, 0)])
  let w = @io.LineWriter::new(inner)
  assert_eq(@io.Write::write(w, b"abcd\n", 0, 5), 5)
  assert_eq(failure(() => @io.write_all_bytes(w, b"new")).kind(), Backend)
  @io.Write::flush(w)
  @io.write_all_bytes(w, b"new\nlast")
  let (out, tail) = w.into_parts()
  assert_eq(Bytes::from_array(out.output), b"abcd\nnew\n")
  assert_eq(tail, b"last")
  let w = @io.LineWriter::new(@io.MemoryWriter::new())
  @io.write_all_bytes(w, Bytes::make(65536, b'a'))
  assert_true(w.into_parts().1.length() <= @io.DEFAULT_CAPACITY)
}

///|
test "duplex adapters keep read-ahead and pending output independent" {
  let w = @io.MemoryWriter::new(max_chunk=1)
  let stream = @io.BufStream::new(@io.MemoryReader::new(b"read"), w, capacity=3)
  assert_eq(@io.BufRead::fill_buf(stream), [b'r', b'e', b'a'])
  @io.BufRead::consume(stream, 1)
  let dst = FixedArray::make(3, b'_')
  @io.Read::read_exact(stream, dst.mut_view())
  assert_eq(dst[:], [b'e', b'a', b'd'])
  @io.Write::write_all(stream, [b'o', b'k'])
  @io.Write::flush(stream)
  let (_, sink) = stream.into_parts()
  @io.Sink::send(sink, b"<...>", 1, 3)
  @io.Sink::close(sink)
  assert_eq(sink.get_mut().to_bytes(), b"ok...")
  assert_eq(sink.get_ref().to_bytes(), w.to_bytes())
}

///|
test "pipe shared reads hand off the queued backing and reject invalid consumption" {
  let (r, w) = @io.MemoryPipe::new()
  let bytes = b"_onetwo_"
  @io.write_all_shared(w, @buffer.SharedBytes::from_bytes(bytes[1:7]))
  assert_eq(failure(() => @io.BufRead::consume(r, 7)).kind(), InvalidInput)
  assert_eq(
    failure(() => @io.Read::try_read_shared(r, -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    @io.Read::try_read_shared(r, 3),
    Some(@buffer.SharedBytes::from_bytes(b"one")),
  )
  let rest = @io.read_to_shared_bytes(r)
  assert_eq(rest.to_bytes(), b"two")
  assert_true(physical_equal(rest.as_bytes_view().data(), bytes))
  @io.Close::close(w)
  assert_eq(failure(() => @io.Write::flush(w)).kind(), Closed)
  @io.Close::close(r)
  assert_eq(failure(() => @io.Read::try_read_shared(r, 1)).kind(), Closed)
  assert_eq(failure(() => @io.read_to_shared_bytes(r)).kind(), Closed)
  assert_eq(failure(() => @io.copy(r, @io.MemoryWriter::new())).kind(), Closed)
}

///|
test "a queue's checked Int32 ceiling applies even when many ranges share one allocation" {
  let (r, w) = @io.MemoryPipe::new()
  let page = @buffer.SharedBytes::from_bytes(Bytes::make(1024 * 1024, b'a'))
  for _ in 0..<2047 {
    @io.write_all_shared(w, page)
  }
  assert_eq(failure(() => @io.write_all_shared(w, page)).kind(), OutOfMemory)
  assert_eq(@io.Read::try_read_shared(r, page.len()), Some(page))
  assert_eq(@io.write_shared(w, page), page.len())
  @io.Close::close(r)
}

///|
test "empty and invalid adapter requests leave input untouched" {
  let r = @io.MemoryReader::new(b"ab")
  let capped = @io.Take::new(r, 2)
  let stream = @io.Chain::new(capped, @io.Empty::new())
  let adapter = @io.BufReaderAdapter::new(@buffer.SharedBytes::new().cursor())
  assert_eq(
    failure(() => @io.Read::try_read_shared(r, -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.Read::try_read_shared(capped, -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.Read::try_read_shared(stream, -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.Read::try_read_shared(adapter, -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    failure(() => @io.Read::try_read_shared(@io.Empty::new(), -1)).kind(),
    InvalidInput,
  )
  assert_eq(
    @io.Read::try_read_shared(stream, 0),
    Some(@buffer.SharedBytes::new()),
  )
  assert_eq(@io.Read::read(capped, [], 0, 0), 0)
  assert_eq(
    failure(() => @io.read_to_shared_bytes(r, initial_capacity=0)).kind(),
    InvalidInput,
  )
  assert_eq(r.remaining(), 2)
  let buffered = @io.BufReader::new(r, capacity=2)
  assert_eq(@io.Read::read(buffered, [], 0, 0), 0)
  let target = FixedArray::make(2, b'_')
  assert_eq(@io.Read::read(buffered, target, 0, 2), 2)
  assert_eq(target.unsafe_reinterpret_as_bytes(), b"ab")
  let cursor = @io.Cursor::new([])
  assert_eq(
    failure(() => @io.Seek::seek(cursor, Start(0x80000000L))).kind(),
    InvalidInput,
  )
  let writer = @io.BufWriter::new(cursor)
  assert_eq(@io.Write::write(writer, b"", 0, 0), 0)
}
