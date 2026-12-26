///|
async test "nested mapping owns its lifetime and indexes relative to its own origin" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/mapped"
  assert_eq(failure(() => @native.MappedBytes::open(path)).kind, NotFound)
  @fs.write_binary(path, b"--a\x00bcde--")
  let parent = @native.MappedBytes::open(path)
  let view = parent.slice(2, 6)
  let child = view.slice(1, 4)
  @io.Close::close(parent)
  @io.Close::close(view)
  assert_eq(parent.len(), 0)
  assert_true(@io.Close::is_closed(view))
  assert_false(@io.Close::is_closed(child))
  assert_eq(child.len(), 4)
  assert_eq(@io.Seek::seek(child, End(-2)), 2L)
  assert_eq(child.read_byte_at(0), b'\x00')
  assert_eq(child.find_byte(b'b'), 1)
  assert_eq(child.find_byte(b'e'), -1)
  assert_eq(child.copy_range(1, 3), b"bcd")
  assert_eq(child.remaining(), 2)
  let dst = FixedArray::make(6, b'!')
  assert_eq(@io.Read::read(child, dst, 1, 4), 2)
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b"!cd!!!")
  assert_eq(@io.Read::read(child, dst, 0, 6), 0)
  assert_eq(failure(() => @io.Seek::seek(child, Current(1))).kind, InvalidInput)
  assert_eq(@io.Seek::stream_position(child), 4L)
  for bad in [-1, 5, 0x7fffffff] {
    assert_eq(failure(() => child.slice(bad, 0)).kind, InvalidInput)
    assert_eq(failure(() => child.copy_range(1, bad)).kind, InvalidInput)
    assert_eq(failure(() => child.read_byte_at(bad)).kind, InvalidInput)
    assert_eq(
      failure(() => @io.Read::read(child, dst, bad, 2)).kind,
      InvalidInput,
    )
  }
  @io.Close::close(child)
  @io.Close::close(child)
  assert_eq(child.remaining(), 0)
  assert_eq(failure(() => child.find_byte(b'a')).kind, Closed)
  assert_eq(failure(() => child.slice(0, 0)).kind, Closed)
  assert_eq(failure(() => @io.Seek::stream_position(child)).kind, Closed)
}

///|
async test "an empty file and an empty final slice need no backing address" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/empty"
  @fs.write_binary(path, b"")
  let data = @native.MappedBytes::open(path)
  let view = data.slice(0, 0)
  assert_eq(data.len(), 0)
  assert_eq(data.find_byte(b'\x00'), -1)
  assert_eq(view.copy_range(0, 0), b"")
  assert_eq(@io.Read::read(view, [], 0, 0), 0)
  assert_eq(failure(() => data.read_byte_at(0)).kind, InvalidInput)
  let f = @native.NativeFile::create(dir + "/sink")
  assert_eq(f.write_mapped(data), 0)
  @io.Close::close(f)
  @io.Close::close(data)
  @io.Close::close(view)
}

///|
async test "mapped transfers to disk and TCP never consume the mapped cursor" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/mapped"
  @fs.write_binary(path, b"_shared_")
  let data = @native.MappedBytes::open(path).slice(1, 6)
  assert_eq(@io.Seek::seek(data, Start(4)), 4L)
  let target = dir + "/output"
  let f = @native.NativeFile::create(target)
  assert_eq(f.write_mapped(data, offset=1, len=4), 4)
  assert_eq(
    failure(() => f.write_mapped(data, offset=3, len=0x7fffffff)).kind,
    InvalidInput,
  )
  @io.Close::close(f)
  assert_eq(@fs.read_binary(target), b"hare")
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let peer = listener.accept()
  @io.Close::close(listener)
  let mut total = 0
  while total < data.len() {
    let n = client.write_mapped(data, offset=total)
    assert_true(n > 0)
    total += n
  }
  assert_eq(@io.Seek::stream_position(data), 4L)
  @io.Close::close(data)
  assert_eq(failure(() => client.write_mapped(data)).kind, Closed)
  client.shutdown_write()
  assert_eq(@io.read_to_shared_bytes(peer).to_bytes(), b"shared")
  @io.Close::close(peer)
  @io.Close::close(client)
}
