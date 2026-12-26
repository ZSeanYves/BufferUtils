///|
async test "file copy checks open file identity before truncating an existing destination" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let input = dir + "/输入"
  let output = dir + "/output"
  @async_io.write_file(input, b"..payload.."[2:9])
  @async_io.write_file(output, b"old trailing bytes")
  for path in [input, dir + "/./输入"] {
    assert_eq(
      failure(() => @async_io.copy_file(input, path)).kind,
      InvalidInput,
    )
    assert_eq(@async_io.read_file(input), b"payload")
  }
  assert_eq(
    failure(() => @async_io.copy_file(input, output, buffer_size=0)).kind,
    InvalidInput,
  )
  assert_eq(@async_io.read_file(output), b"old trailing bytes")
  let log = []
  let done = @async_io.copy_file(input, output, buffer_size=3, on_progress=p => {
    log.push(p.bytes_copied)
  })
  assert_eq(done.bytes_copied, 7L)
  assert_eq(log, [3L, 6L, 7L])
  assert_eq(@async_io.read_file(output), b"payload")
  @async_io.write_file(input, b"")
  assert_eq(@async_io.copy_file(input, output).bytes_copied, 0L)
  assert_eq(@async_io.read_file(output), b"")
}

///|
#cfg(not(platform="windows"))
async test "following a symbolic link cannot truncate the copy source" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let file = dir + "/file"
  let link = dir + "/alias"
  @async_io.write_file(file, b"keep")
  @fs.symlink(target=file, link)
  assert_eq(failure(() => @async_io.copy_file(file, link)).kind, InvalidInput)
  assert_eq(@async_io.read_file(file), b"keep")
}

///|
async test "concurrent file writes share a serialized seek cursor" {
  let dir = @fs.tmpdir(prefix="bufferutils")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/offsets"
  let missing = failure(() => @async_io.AsyncFile::open_read(path))
  assert_eq((missing.kind, missing.path), (NotFound, path))
  assert_true(missing.raw_code != 0)
  let file = @async_io.AsyncFile::create(path)
  @async.with_task_group(g => {
    let a = g.spawn(() => @async_io.write_all(file, b"abc"))
    let b = g.spawn(() => @async_io.write_all(file, b"xyz"))
    a.wait()
    b.wait()
  })
  assert_eq(@async_io.AsyncSeek::stream_position(file), 6L)
  file.sync(only_data=true)
  assert_eq(@async_io.AsyncSeek::seek(file, End(-3)), 3L)
  let buf = @async_io.AsyncBufWriter::new(file, capacity=4)
  @async_io.write_all(buf, b"!")
  assert_eq(@async_io.AsyncSeek::stream_position(buf), 4L)
  assert_eq(@async_io.AsyncSeek::seek(buf, Start(0)), 0L)
  let bytes = @async_io.read_to_end(file)
  assert_true(bytes == b"abc!yz" || bytes == b"xyz!bc")
  assert_eq(
    @async_io.AsyncSeek::seek(file, Start(0x7fffffffffffffffL)),
    0x7fffffffffffffffL,
  )
  assert_eq(failure(() => @async_io.write_all(file, b"x")).kind, InvalidInput)
  @async_io.AsyncClose::close(file)
  @async_io.AsyncClose::close(file)
  assert_true(@async_io.AsyncClose::is_closed(file))
  assert_eq(failure(() => file.sync()).kind, Closed)
  let r = @async_io.AsyncFile::open_read(path)
  assert_eq(@async_io.AsyncWrite::write(r, b"", offset=0, len=0), 0)
  assert_eq(failure(() => @async_io.write_all(r, b"oops")).kind, InvalidInput)
  assert_eq(@async_io.read_to_end(r), bytes)
  @async_io.AsyncClose::close(r)
  assert_eq(
    failure(() => @async_io.read_file(path + "\u0000extra")).kind,
    InvalidInput,
  )
}

///|
async test "TCP half-close signals EOF and still permits the reply" {
  @async.with_timeout(5000, () => {
    let server = @async_io.AsyncTcpListener::bind("127.0.0.1:0")
    let client = @async_io.AsyncTcpStream::connect(
      "127.0.0.1",
      server.local_port(),
    )
    let peer = server.accept()
    @async_io.AsyncClose::close(server)
    assert_true(@async_io.AsyncClose::is_closed(server))
    assert_eq(failure(() => server.accept()).kind, Closed)
    assert_eq(@async_io.AsyncRead::read(client, []), 0)
    assert_eq(@async_io.AsyncWrite::write(client, b"", offset=0, len=0), 0)
    @async_io.write_all(client, b"request")
    @async_io.AsyncWrite::shutdown(client)
    @async_io.AsyncWrite::shutdown(client)
    assert_eq(@async_io.read_to_end(peer), b"request")
    assert_eq(failure(() => @async_io.write_all(client, b"x")).kind, Closed)
    @async_io.write_all(peer, b"reply")
    @async_io.AsyncWrite::flush(peer)
    @async_io.AsyncClose::close(peer)
    assert_eq(@async_io.read_to_end(client), b"reply")
    @async_io.AsyncClose::close(client)
    assert_true(@async_io.AsyncClose::is_closed(client))
    assert_eq(failure(() => @async_io.read_to_end(client)).kind, Closed)
  })
  assert_eq(
    failure(() => @async_io.AsyncTcpListener::bind("malformed")).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @async_io.AsyncTcpStream::connect("127.0.0.1", 65536)).kind,
    InvalidInput,
  )
}
