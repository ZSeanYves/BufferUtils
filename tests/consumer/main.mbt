///|
/// Print the complete visible state after each edit. A matching total
/// length alone would miss divergent split offsets or stale snapshot data.
fn edits() -> Unit raise {
  let buf = @buffer.BytesMut::new(capacity=32)
  let mut snapshot = @buffer.SharedBytes::new()
  let mut seed = 7U
  for i in 0..<8192 {
    seed = seed * 1664525U + 1013904223U
    let n = (seed >> 8).reinterpret_as_int() % (buf.len() + 1)
    if buf.len() > 128 {
      buf.truncate(64)
    } else {
      match seed >> 28 {
        0 => buf.advance(n)
        1 => buf.truncate(n)
        2 =>
          buf.resize(
            (seed >> 16).reinterpret_as_int() % 128,
            value=seed.to_byte(),
          )
        3 => {
          let head = buf.split_to(n)
          snapshot = head.freeze()
        }
        4 => {
          let tail = buf.split_off(n)
          tail.put_u8(seed.to_byte())
          buf.unsplit(tail)
        }
        5 => buf.extend_from_within(n, buf.len())
        6 => snapshot = buf.freeze()
        7 => buf.put_bytes(snapshot)
        8 => buf.put_u16_be(seed.to_uint16())
        9 => buf.put_u16_le(seed.to_uint16())
        10 => buf.put_u32_be(seed)
        11 => buf.put_i32_le(seed.reinterpret_as_int())
        12 => buf.put_u64_be(seed.to_uint64() << 25)
        13 => buf.put_i64_le(seed.reinterpret_as_int().to_int64())
        14 => buf.reserve(n)
        _ => buf.put_u8(seed.to_byte())
      }
    }
    println(
      "edit \{i} \{@hex.encode(Bytes::from_array(buf.view()))} \{@hex.encode(snapshot.as_bytes_view())}",
    )
  }
}

///|
fn decode() -> Unit raise {
  let data = Bytes::makei(73, i => (i * 57 + 19).to_byte())
  for split in 0..<=data.length() {
    let parts = @buffer.SegmentedBuf::new()
    parts.push(@buffer.SharedBytes::copy_from_bytes(data[:split]))
    parts.push(@buffer.SharedBytes::copy_from_bytes(data[split:]))
    ignore(@buffer.Buf::get_u8(parts))
    while parts.has_remaining() {
      let a = @buffer.Buf::get_i16_be(parts)
      let b = @buffer.Buf::get_u16_le(parts)
      let c = @buffer.Buf::get_i32_le(parts)
      let d = @buffer.Buf::get_u64_be(parts)
      let e = @buffer.Buf::get_i64_le(parts)
      println("field \{split} \{a} \{b} \{c} \{d} \{e} \{parts.remaining()}")
    }
  }
}

///|
fn streams() -> Unit raise {
  let input = Bytes::makei(129, i => (i * 9 % 17).to_byte())
  for size in 1..<=16 {
    let cursor = @io.Cursor::new(input.to_array())
    let r = @io.BufReader::new(cursor, capacity=size)
    for _ in 0..<5 {
      let part = []
      ignore(@io.BufRead::read_until(r, 4, part))
      let pos = @io.Seek::stream_position(r)
      println("record \{size} \{pos} \{@hex.encode(Bytes::from_array(part))}")
      r.seek_relative(1)
    }
    let writer = @io.MemoryWriter::new(max_chunk=size)
    let source = @io.Chain::new(
      @io.Take::new(r, 12),
      @io.MemoryReader::new(b"end"),
    )
    let total = @io.copy(source, writer, buffer_size=size)
    println("copy \{size} \{total} \{@hex.encode(writer.to_bytes())}")
    let pos = @io.Seek::seek(cursor, End(3))
    @io.write_all_bytes(cursor, b"x")
    println("gap \{pos} \{@hex.encode(cursor.to_bytes())}")
  }
}

///|
async fn duplex() -> Unit {
  for size in 1..<=16 {
    let (a, b) = @async_io.duplex(capacity=size)
    let data = Bytes::makei(33, i => (i + size).to_byte())
    let written = @async_io.AsyncWrite::write(
      a,
      data,
      offset=0,
      len=data.length(),
    )
    let first = @async_io.AsyncRead::read_u8(b)
    let extra = @async_io.AsyncWrite::write(
      a,
      data,
      offset=written,
      len=data.length() - written,
    )
    @async_io.AsyncWrite::shutdown(a)
    let rest = @async_io.read_to_end(b)
    @async_io.write_all(b, b"!")
    @async_io.AsyncWrite::shutdown(b)
    let reply = @async_io.read_to_end(a)
    println(
      "flow \{size} \{written} \{first.to_int()} \{extra} \{@hex.encode(rest)} \{@hex.encode(reply)}",
    )
  }
}

///|
async fn files() -> Unit {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/test"
  let f = @native.NativeFile::create(path)
  @io.write_all_bytes(f, b"..file..")
  @io.Close::close(f)
  let mapped = @native.MappedBytes::open(path)
  let view = mapped.slice(2, 4)
  @io.Close::close(mapped)
  println("file \{@hex.encode(view.copy_range(0,4))}")
  @io.Close::close(view)
}

///|
fn main {
  edits()
  decode()
  streams()
  @async.with_timeout(10000, duplex)
  files()
}
