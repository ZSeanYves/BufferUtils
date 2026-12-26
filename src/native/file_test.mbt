///|
fn[T] failure(run : () -> T raise @io.IoError) -> @io.IoFailure raise {
  try run() catch {
    e => e.details()
  } noraise {
    _ => fail("expected I/O failure")
  }
}

///|
async test "independent open modes, large cursor, append and explicit durability" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/试验.bin"
  let missing = failure(() => @native.NativeFile::open_read(path))
  assert_eq((missing.kind, missing.path), (NotFound, path))
  assert_true(missing.raw_code > 0)
  let create = @native.NativeOpenOptions::write_create_new()
  let f = @native.NativeFile::open(path, create)
  assert_eq(f.path(), path)
  assert_eq(
    failure(() => @native.NativeFile::open(path, create)).kind,
    AlreadyExists,
  )
  assert_eq(failure(() => @io.Read::read(f, [], 0, 0)).kind, InvalidInput)
  @io.write_all_bytes(f, b"abcdef")
  @io.Write::flush(f)
  f.sync_data()
  f.sync_all()
  assert_eq(@io.Seek::seek(f, Start(0x100000002L)), 0x100000002L)
  assert_eq(@io.Seek::stream_position(f), 0x100000002L)
  @io.Close::close(f)
  @io.Close::close(f)
  assert_true(@io.Close::is_closed(f))
  assert_eq(failure(() => f.sync_data()).kind, Closed)
  assert_eq(failure(() => @io.Seek::rewind(f)).kind, Closed)
  let a = @native.NativeFile::append(path)
  @io.Seek::rewind(a)
  @io.write_all_bytes(a, b"g")
  @io.Close::close(a)
  let rw = @native.NativeFile::open(
    path,
    @native.NativeOpenOptions::read_write(),
  )
  assert_eq(@io.Seek::seek(rw, End(-3)), 4L)
  assert_eq(@io.Write::write(rw, b"X", 0, 1), 1)
  @io.Seek::rewind(rw)
  let dst = FixedArray::make(9, b'.')
  @io.Read::read_exact(rw, dst.mut_view(start=1, end=8))
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b".abcdXfg.")
  assert_eq(failure(() => @io.Seek::seek(rw, Current(-8))).kind, InvalidInput)
  @io.Close::close(rw)
  let reader = @native.NativeFile::open_read(path)
  assert_eq(
    failure(() => @io.Write::write(reader, b"!", 0, 1)).kind,
    InvalidInput,
  )
  @io.Close::close(reader)
  assert_eq(failure(() => @io.Read::read(reader, dst, 0, 1)).kind, Closed)
  let empty = @native.NativeFile::create(path)
  @io.Close::close(empty)
  assert_eq(@fs.file_size(path), 0L)
}

///|
test "file open rejects invalid names and modes before touching the OS" {
  for name in ["", "a\u0000b"] {
    assert_eq(
      failure(() => @native.NativeFile::create(name)).kind,
      InvalidInput,
    )
  }
  for
    mode in [
      @native.NativeOpenOptions::new(),
      { ..@native.NativeOpenOptions::read(), create: true, },
      { ..@native.NativeOpenOptions::write_append(), truncate: true, },
    ] {
    assert_eq(
      failure(() => @native.NativeFile::open("unused", mode)).kind,
      InvalidInput,
    )
  }
}

///|
async test "native scatter and gather skip empty ranges and respect partial batches" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/batch"
  let f = @native.NativeFile::create(path)
  let vectors = Array::make(96, @io.IoSlice::new(b"", 0, 0))
  for _ in 0..<100 {
    vectors.push(@io.IoSlice::new(b".ab.", 1, 2))
  }
  assert_eq(@io.Write::write_vectored(f, []), 0)
  let mut sent = 0
  while sent < 200 {
    let start = if sent == 0 { 0 } else { 96 + sent / 2 }
    let n = @io.Write::write_vectored(f, vectors[start:])
    assert_true(n > 0 && n % 2 == 0)
    if !@io.Write::is_write_vectored(f) {
      assert_eq(n, 2)
    }
    sent += n
  }
  @io.Close::close(f)
  assert_eq(
    failure(() => @io.Write::write_vectored(f, vectors[:])).kind,
    Closed,
  )
  let r = @native.NativeFile::open_read(path)
  let dst = FixedArray::make(300, b'_')
  let views = Array::make(96, @io.IoSliceMut::new(dst, 0, 0))
  for i in 0..<100 {
    views.push(@io.IoSliceMut::new(dst, 3 * i, 2))
  }
  assert_eq(@io.Read::read_vectored(r, []), 0)
  let mut got = 0
  while got < sent {
    let start = if got == 0 { 0 } else { 96 + got / 2 }
    let n = @io.Read::read_vectored(r, views[start:])
    assert_true(n > 0 && n % 2 == 0)
    if !@io.Read::is_read_vectored(r) {
      assert_eq(n, 2)
    }
    got += n
  }
  assert_eq(got, 200)
  for i in 0..<100 {
    assert_eq(dst[3 * i:3 * i + 3], [b'a', b'b', b'_'])
  }
  @io.Close::close(r)
}
