///|
let native_test_dir = ".tmp/bufferutils-native"

///|
fn ensure_native_test_dir() -> Unit raise @fs.IOError {
  if !@fs.path_exists(".tmp") {
    @fs.create_dir(".tmp")
  }
  if !@fs.path_exists(native_test_dir) {
    @fs.create_dir(native_test_dir)
  }
}

///|
test "NativeFile v1 streams, flushes, seeks, and closes" {
  ensure_native_test_dir()
  let path = native_test_dir + "/roundtrip.bin"
  let writer = @native.NativeFile::create(path)
  assert_true(
    try {
      ignore(@io.Write::write(writer, b"x", 2, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_eq(writer.path(), path)
  ignore(@io.Write::write(writer, b"", 0, 0))
  @io.Write::write_all(writer, [b'a', b'b', b'c', b'd'][:])
  @io.Write::flush(writer)
  assert_eq(@io.Seek::seek(writer, @io.Start(1L)), 1L)
  @io.Write::write_all(writer, [b'Z'][:])
  @io.Close::close(writer)
  assert_eq(@io.Close::is_closed(writer), true)

  let reader = @native.NativeFile::open_read(path)
  let direct = FixedArray::make(1, (0).to_byte())
  assert_eq(@io.Read::read(reader, direct, 0, 0), 0)
  assert_eq(@io.Seek::stream_position(reader), 0L)
  let output = Array::make(4, (0).to_byte())
  @io.Read::read_exact(reader, output.mut_view())
  assert_eq(output, [b'a', b'Z', b'c', b'd'])
  assert_eq(@io.Seek::seek(reader, @io.End(-1L)), 3L)
  assert_eq(@io.Seek::seek(reader, @io.Current(0L)), 3L)
  let tail = Array::make(1, (0).to_byte())
  assert_eq(@io.Read::read_array(reader, tail.mut_view()), 1)
  assert_eq(tail[0], b'd')
  @io.Close::close(reader)
  assert_true(
    try {
      ignore(@io.Read::read(reader, direct, 0, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(@io.Seek::seek(reader, @io.Current(0L)))
      false
    } catch {
      _ => true
    },
  )
}

///|
test "NativeFile fixed-array reads honor destination offsets" {
  ensure_native_test_dir()
  let path = native_test_dir + "/fixed-read.bin"
  @fs.write_bytes_to_file(path, Bytes::from_array([b'a', b'b', b'c', b'd'][:]))
  let reader = @native.NativeFile::open_read(path)
  let destination = FixedArray::make(6, b'-')
  assert_eq(@io.Read::read_fixed(reader, destination, 2, 3), 3)
  assert_eq(destination[0], b'-')
  assert_eq(destination[1], b'-')
  assert_eq(destination[2], b'a')
  assert_eq(destination[3], b'b')
  assert_eq(destination[4], b'c')
  assert_eq(destination[5], b'-')
  assert_eq(@io.Read::read_fixed(reader, destination, 0, 0), 0)
  let invalid = try {
    ignore(@io.Read::read_fixed(reader, destination, -1, 1))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(invalid, true)
  @io.Close::close(reader)
  let closed = try {
    ignore(@io.Read::read_fixed(reader, destination, 0, 1))
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed, true)
}

///|
test "NativeFile vectored I/O preserves ordering" {
  ensure_native_test_dir()
  let path = native_test_dir + "/vectored.bin"
  let writer = @native.NativeFile::create(path)
  let sources = [
    @io.IoSlice::new(b"", 0, 0),
    @io.IoSlice::new(b"-ab-", 1, 2),
    @io.IoSlice::new(b"cd", 0, 2),
  ]
  let write_vectored = @io.Write::is_write_vectored(writer)
  let written = @io.Write::write_vectored(writer, sources[:])
  assert_eq(written, if write_vectored { 4 } else { 2 })
  if !write_vectored {
    assert_eq(@io.Write::write(writer, b"cd", 0, 2), 2)
  }
  assert_eq(@io.Write::write_vectored(writer, [][:]), 0)
  @io.Close::close(writer)
  let closed_write = try {
    ignore(@io.Write::write_vectored(writer, sources[:]))
    false
  } catch {
    _ => true
  }
  assert_eq(closed_write, true)

  let reader = @native.NativeFile::open_read(path)
  let first = FixedArray::make(3, b'-')
  let second = FixedArray::make(3, b'-')
  let destinations = [
    @io.IoSliceMut::new(first, 1, 2),
    @io.IoSliceMut::new(second, 0, 2),
  ]
  let read_vectored = @io.Read::is_read_vectored(reader)
  let read = @io.Read::read_vectored(reader, destinations[:])
  assert_eq(read, if read_vectored { 4 } else { 2 })
  if !read_vectored {
    assert_eq(@io.Read::read(reader, second, 0, 2), 2)
  }
  assert_eq(first.unsafe_reinterpret_as_bytes(), b"-ab")
  assert_eq(second.unsafe_reinterpret_as_bytes(), b"cd-")
  let empty = [@io.IoSliceMut::new(first, 0, 0)]
  assert_eq(@io.Read::read_vectored(reader, empty[:]), 0)
  @io.Close::close(reader)
}

///|
test "NativeFile vectored methods retain access and closed errors" {
  ensure_native_test_dir()
  let path = native_test_dir + "/vectored-errors.bin"
  @fs.write_bytes_to_file(path, b"x")
  let reader = @native.NativeFile::open_read(path)
  let writable = FixedArray::make(1, (0).to_byte())
  let destinations = [@io.IoSliceMut::new(writable, 0, 1)]
  let write_on_read_only = try {
    ignore(@io.Read::read_vectored(reader, destinations[:]))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(write_on_read_only, false)
  let sources = [@io.IoSlice::new(b"x", 0, 1)]
  let write_error = try {
    ignore(@io.Write::write_vectored(reader, sources[:]))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(write_error, true)
  @io.Close::close(reader)
  let closed_result = try {
    ignore(@io.Read::read_vectored(reader, destinations[:]))
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed_result, true)
}

///|
test "NativeFile v1 reports closed and missing resources structurally" {
  let missing = try {
    ignore(@native.NativeFile::open_read(native_test_dir + "/missing.bin"))
    false
  } catch {
    error => error.kind() == @io.NotFound && error.raw_code() != 0
  }
  assert_eq(missing, true)
  let missing_map = try {
    ignore(@native.MappedBytes::open(native_test_dir + "/missing.bin"))
    false
  } catch {
    error => error.kind() == @io.NotFound && error.raw_code() != 0
  }
  assert_eq(missing_map, true)
}

///|
test "NativeFile v1 append preserves existing bytes" {
  ensure_native_test_dir()
  let path = native_test_dir + "/append.bin"
  let first = @native.NativeFile::create(path)
  @io.Write::write_all(first, [b'a', b'b'][:])
  @io.Close::close(first)
  let second = @native.NativeFile::append(path)
  @io.Write::write_all(second, [b'c', b'd'][:])
  @io.Close::close(second)
  let reader = @native.NativeFile::open_read(path)
  let output = Array::make(4, (0).to_byte())
  @io.Read::read_exact(reader, output.mut_view())
  assert_eq(output, [b'a', b'b', b'c', b'd'])
  @io.Close::close(reader)
}

///|
test "MappedBytes v1 shares slices and closes idempotently" {
  ensure_native_test_dir()
  let path = native_test_dir + "/mapped.bin"
  @fs.write_bytes_to_file(
    path,
    Bytes::from_array([b'a', b'b', b'c', b'd', b'e'][:]),
  )
  let root = @native.MappedBytes::open(path)
  let slice = root.slice(1, 3)
  assert_eq(root.len(), 5)
  assert_eq(slice.len(), 3)
  assert_eq(slice.read_byte_at(0), b'b')
  assert_eq(slice.find_byte(b'd'), 2)
  let mapped_dst = FixedArray::make(1, (0).to_byte())
  assert_eq(@io.Read::read(slice, mapped_dst, 0, 0), 0)
  assert_true(
    try {
      ignore(@io.Read::read(slice, mapped_dst, 2, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_eq(@io.Seek::seek(slice, @io.Start(0L)), 0L)
  assert_eq(@io.Seek::stream_position(slice), 0L)
  assert_eq(@io.Seek::seek(slice, @io.Current(1L)), 1L)
  assert_true(
    try {
      ignore(@io.Seek::seek(slice, @io.Start(-1L)))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(slice.copy_range(9, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_eq(slice.copy_range(0, 3), Bytes::from_array([b'b', b'c', b'd'][:]))
  assert_eq(@io.Seek::seek(slice, @io.End(-1L)), 2L)
  let tail = Array::make(1, (0).to_byte())
  @io.Read::read_exact(slice, tail.mut_view())
  assert_eq(tail[0], b'd')
  @io.Close::close(root)
  assert_eq(@io.Close::is_closed(slice), false)
  @io.Close::close(slice)
  @io.Close::close(slice)
  assert_eq(@io.Close::is_closed(slice), true)
  assert_true(
    try {
      ignore(slice.slice(0, 0))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(slice.copy_range(0, 0))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(slice.find_byte(b'a'))
      false
    } catch {
      _ => true
    },
  )
}

///|
test "NativeTcp performs a loopback roundtrip and closes idempotently" {
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let port = listener.local_port()
  assert_true(port > 0)
  let client = @native.NativeTcpStream::connect("127.0.0.1", port)
  let server = listener.accept()
  assert_eq(client.read_timeout_ms(), None)
  assert_eq(client.write_timeout_ms(), None)
  assert_true(client.local_port() > 0)
  assert_eq(client.peer_port(), port)
  let client_local = client.local_addr()
  let client_peer = client.peer_addr()
  let listener_local = listener.local_addr()
  assert_eq(client_local.family, @native.SocketAddressFamily::Ipv4)
  assert_eq(client_peer.family, @native.SocketAddressFamily::Ipv4)
  assert_eq(client_local.host, "127.0.0.1")
  assert_eq(client_peer.host, "127.0.0.1")
  assert_eq(client_peer.port, port)
  assert_eq(listener_local.port, port)
  let empty = FixedArray::make(1, (0).to_byte())
  assert_eq(@io.Read::read(client, empty, 0, 0), 0)
  assert_eq(@io.Write::write(client, b"", 0, 0), 0)

  @io.Write::write_all(client, [b'p', b'i', b'n', b'g'][:])
  @io.Write::flush(client)
  let request = FixedArray::make(6, b'-')
  assert_eq(@io.Read::read_fixed(server, request, 1, 4), 4)
  assert_eq(request.unsafe_reinterpret_as_bytes(), b"-ping-")
  assert_eq(@io.Read::read_fixed(server, request, 0, 0), 0)
  let invalid_read = try {
    ignore(@io.Read::read_fixed(server, request, -1, 1))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(invalid_read, true)

  @io.Write::write_all(server, [b'p', b'o', b'n', b'g'][:])
  let response = Array::make(4, (0).to_byte())
  @io.Read::read_exact(client, response.mut_view())
  assert_eq(response, [b'p', b'o', b'n', b'g'])
  client.set_timeouts(1000, 1000)
  assert_eq(client.read_timeout_ms(), Some(1000))
  assert_eq(client.write_timeout_ms(), Some(1000))
  client.shutdown_both()
  server.shutdown_both()

  @io.Close::close(client)
  @io.Close::close(client)
  let closed_read = try {
    ignore(@io.Read::read_fixed(client, request, 0, 1))
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed_read, true)
  let closed_destinations = [@io.IoSliceMut::new(request, 0, 1)]
  assert_eq(
    try {
      ignore(@io.Read::read_vectored(client, closed_destinations[:]))
      false
    } catch {
      error => error.kind() == @io.Closed
    },
    true,
  )
  let closed_sources = [@io.IoSlice::new(b"x", 0, 1)]
  assert_eq(
    try {
      ignore(@io.Write::write_vectored(client, closed_sources[:]))
      false
    } catch {
      error => error.kind() == @io.Closed
    },
    true,
  )
  assert_eq(
    try {
      ignore(client.local_addr())
      false
    } catch {
      error => error.kind() == @io.Closed
    },
    true,
  )
  assert_eq(
    try {
      ignore(client.read_timeout_ms())
      false
    } catch {
      error => error.kind() == @io.Closed
    },
    true,
  )
  assert_eq(
    try {
      ignore(client.write_timeout_ms())
      false
    } catch {
      error => error.kind() == @io.Closed
    },
    true,
  )
  @io.Close::close(server)
  @io.Close::close(listener)
  assert_eq(@io.Close::is_closed(client), true)
  assert_eq(@io.Close::is_closed(listener), true)
}

///|
test "native access-mode and closed mmap branches remain structured" {
  ensure_native_test_dir()
  let path = native_test_dir + "/access-mode.bin"
  let writer = @native.NativeFile::create(path)
  let destination = FixedArray::make(1, b'-')
  let destinations = [@io.IoSliceMut::new(destination, 0, 1)]
  assert_eq(
    try {
      ignore(@io.Read::read_vectored(writer, destinations[:]))
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
    true,
  )
  @io.Close::close(writer)
  @fs.write_bytes_to_file(path, b"abc")
  let mapped = @native.MappedBytes::open(path)
  assert_eq(mapped.len(), 3)
  @io.Close::close(mapped)
  assert_eq(mapped.len(), 0)
}

///|
test "NativeTcp vectored I/O preserves one ordered message" {
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let server = listener.accept()
  let message = [
    @io.IoSlice::new(b"vec", 0, 3),
    @io.IoSlice::new(b"tored", 0, 5),
  ]
  assert_eq(@io.Write::write_vectored(client, message[:]), 8)
  assert_eq(@io.Write::is_write_vectored(client), true)
  let left = FixedArray::make(3, (0).to_byte())
  let right = FixedArray::make(5, (0).to_byte())
  let destinations = [
    @io.IoSliceMut::new(left, 0, 3),
    @io.IoSliceMut::new(right, 0, 5),
  ]
  assert_eq(@io.Read::read_vectored(server, destinations[:]), 8)
  assert_eq(left.unsafe_reinterpret_as_bytes(), b"vec")
  assert_eq(right.unsafe_reinterpret_as_bytes(), b"tored")
  assert_eq(@io.Read::is_read_vectored(server), true)
  @io.Close::close(client)
  @io.Close::close(server)
  @io.Close::close(listener)
}

///|
test "Native TCP validates ranges and closed resource errors" {
  let invalid_host = try {
    ignore(@native.NativeTcpStream::connect("", 1))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_true(invalid_host)
  assert_true(
    try {
      ignore(@native.NativeTcpStream::connect("127.0.0.1", 70000))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(@native.NativeTcpListener::bind("127.0.0.1", 70000))
      false
    } catch {
      _ => true
    },
  )
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let server = listener.accept()
  let destination = FixedArray::make(1, (0).to_byte())
  assert_true(
    try {
      ignore(@io.Read::read(client, destination, 2, 1))
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  assert_true(
    try {
      ignore(@io.Write::write(client, b"x", 2, 1))
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  assert_true(
    try {
      client.set_timeouts(-1, 1)
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  client.shutdown_read()
  client.shutdown_write()
  @io.Close::close(client)
  @io.Close::close(server)
  @io.Close::close(listener)
  assert_true(
    try {
      ignore(@io.Read::read(client, destination, 0, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(@io.Write::write(client, b"x", 0, 1))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      client.shutdown_read()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      client.shutdown_write()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      client.shutdown_both()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      client.set_timeouts(1, 1)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(client.local_port())
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(client.peer_port())
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      ignore(listener.accept())
      false
    } catch {
      _ => true
    },
  )
}

///|
test "Native resources reject operations after close and wrong access mode" {
  ensure_native_test_dir()
  let path = native_test_dir + "/access.bin"
  let writer = @native.NativeFile::create(path)
  let read_wrong = try {
    ignore(
      @io.Read::read_array(writer, Array::make(1, (0).to_byte()).mut_view()),
    )
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(read_wrong, true)
  let fixed_read_wrong = try {
    ignore(@io.Read::read_fixed(writer, FixedArray::make(1, b'\x00'), 0, 1))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(fixed_read_wrong, true)
  @io.Close::close(writer)
  let closed_write = try {
    ignore(@io.Write::write_array(writer, [b'x'][:]))
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed_write, true)

  let reader = @native.NativeFile::open_read(path)
  let write_wrong = try {
    ignore(@io.Write::write_array(reader, [b'x'][:]))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(write_wrong, true)
  @io.Close::close(reader)

  let mapped = @native.MappedBytes::open(path)
  let bad_slice = try {
    ignore(mapped.slice(99, 1))
    false
  } catch {
    error => error.kind() == @io.InvalidInput
  }
  assert_eq(bad_slice, true)
  @io.Close::close(mapped)
  let closed_map = try {
    ignore(mapped.read_byte_at(0))
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed_map, true)

  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  @io.Close::close(listener)
  let closed_listener = try {
    ignore(listener.local_port())
    false
  } catch {
    error => error.kind() == @io.Closed
  }
  assert_eq(closed_listener, true)
}

///|
test "NativeOpenOptions and durability APIs cover resource paths" {
  ensure_native_test_dir()
  let path = native_test_dir + "/open-options.bin"
  ignore(@native.NativeOpenOptions::read())
  ignore(@native.NativeOpenOptions::write())
  let writer = @native.NativeFile::open(
    path,
    @native.NativeOpenOptions::write_truncate(),
  )
  @io.Write::write_all(writer, [b'a', b'b'][:])
  writer.sync_data()
  writer.sync_all()
  @io.Close::close(writer)

  let reader_writer = @native.NativeFile::open(
    path,
    @native.NativeOpenOptions::read_write(),
  )
  ignore(@io.Seek::seek(reader_writer, @io.End(0L)))
  @io.Write::write_all(reader_writer, [b'c'][:])
  @io.Close::close(reader_writer)

  let appended = @native.NativeFile::open(
    path,
    @native.NativeOpenOptions::write_append(),
  )
  @io.Write::write_all(appended, [b'd'][:])
  @io.Close::close(appended)
  let create_new = try {
    ignore(
      @native.NativeFile::open(
        path,
        @native.NativeOpenOptions::write_create_new(),
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(create_new)
}

///|
test "NativeFile validates empty paths, modes, and closed durability" {
  assert_true(
    try {
      ignore(@native.NativeFile::open_read(""))
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  assert_true(
    try {
      ignore(
        @native.NativeFile::open("unused", @native.NativeOpenOptions::new()),
      )
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  let file = @native.NativeFile::open_read(native_test_dir + "/roundtrip.bin")
  let dst = FixedArray::make(1, (0).to_byte())
  assert_true(
    try {
      ignore(@io.Read::read(file, dst, 2, 1))
      false
    } catch {
      error => error.kind() == @io.InvalidInput
    },
  )
  @io.Close::close(file)
  assert_true(
    try {
      file.sync_all()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      file.sync_data()
      false
    } catch {
      _ => true
    },
  )
}

///|
test "empty vector entries do not consume the native I/O limit" {
  ensure_native_test_dir()
  let path = native_test_dir + "/vector-prefix.bin"
  let writer = @native.NativeFile::create(path)
  let sources = Array::make(64, @io.IoSlice::new(b"", 0, 0))
  sources.push(@io.IoSlice::new(b"x", 0, 1))
  let sent = @io.Write::write_vectored(writer, sources[:])
  @io.Close::close(writer)
  assert_eq(sent, 1)
  let reader = @native.NativeFile::open_read(path)
  let dst = FixedArray::make(1, b'-')
  let parts = Array::make(64, @io.IoSliceMut::new(dst, 0, 0))
  parts.push(@io.IoSliceMut::new(dst, 0, 1))
  let received = @io.Read::read_vectored(reader, parts[:])
  @io.Close::close(reader)
  assert_eq(received, 1)
  assert_eq(dst[0], b'x')
}

///|
test "closed mapping never returns negative progress" {
  ensure_native_test_dir()
  let path = native_test_dir + "/closed-read.bin"
  @fs.write_bytes_to_file(path, b"abc")
  let file = @native.MappedBytes::open(path)
  ignore(@io.Seek::seek(file, Start(1L)))
  @io.Close::close(file)
  assert_eq(file.remaining(), 0)
  let closed = try {
    ignore(@io.Read::read(file, FixedArray::make(1, b'-'), 0, 1))
    false
  } catch {
    err => err.kind() == @io.Closed
  }
  assert_true(closed)
  let seek_closed = try {
    ignore(@io.Seek::seek(file, Start(0L)))
    false
  } catch {
    err => err.kind() == @io.Closed
  }
  assert_true(seek_closed)
  let position_closed = try {
    ignore(@io.Seek::stream_position(file))
    false
  } catch {
    err => err.kind() == @io.Closed
  }
  assert_true(position_closed)
}

///|
test "IPv6 listeners report their numeric loopback address when available" {
  let listener = @native.NativeTcpListener::bind("::1", 0) catch {
    // Some hosts disable IPv6 on loopback.
    _ => return
  }
  let address = listener.local_addr()
  @io.Close::close(listener)
  assert_eq(address.family, @native.SocketAddressFamily::Ipv6)
  assert_eq(address.host, "::1")
  assert_true(address.port > 0)
}

///|
test "TCP writes after write shutdown return errors without terminating the process" {
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let server = listener.accept()
  client.shutdown_write()
  let scalar_failed = try {
    ignore(@io.Write::write(client, b"x", 0, 1))
    false
  } catch {
    _ => true
  }
  let vectored_failed = try {
    ignore(@io.Write::write_vectored(client, [@io.IoSlice::new(b"x", 0, 1)][:]))
    false
  } catch {
    _ => true
  }
  @io.Close::close(client)
  @io.Close::close(server)
  @io.Close::close(listener)
  assert_true(scalar_failed)
  assert_true(vectored_failed)
}

///|
test "mapped slices write directly to files and TCP without moving the cursor" {
  ensure_native_test_dir()
  let src = native_test_dir + "/mapped-source.bin"
  let dst = native_test_dir + "/mapped-target.bin"
  @fs.write_bytes_to_file(src, b"__payload__")
  let parent = @native.MappedBytes::open(src)
  let view = parent.slice(2, 7)
  @io.Close::close(parent)
  let file = @native.NativeFile::create(dst)
  assert_eq(file.write_mapped(view, offset=1, len=4), 4)
  let invalid = try {
    ignore(file.write_mapped(view, offset=6, len=2))
    false
  } catch {
    err => err.kind() == @io.InvalidInput
  }
  assert_true(invalid)
  @io.Close::close(file)
  assert_eq(@fs.read_file_to_bytes(dst), b"aylo")
  let reader = @native.NativeFile::open_read(dst)
  assert_true(
    try {
      ignore(reader.write_mapped(view))
      false
    } catch {
      err => err.kind() == @io.InvalidInput
    },
  )
  @io.Close::close(reader)
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let sender = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let receiver = listener.accept()
  let mut sent = 0
  while sent < view.len() {
    let n = sender.write_mapped(view, offset=sent)
    assert_true(n > 0)
    sent += n
  }
  sender.shutdown_write()
  assert_eq(@io.read_to_string(receiver), "payload")
  assert_eq(@io.Seek::stream_position(view), 0L)
  let storage = FixedArray::make(10, b'-')
  assert_eq(@io.Read::read(view, storage, 1, 9), 7)
  assert_eq(storage.unsafe_reinterpret_as_bytes(), b"-payload--")
  @io.Close::close(view)
  assert_true(
    try {
      ignore(sender.write_mapped(view, len=1))
      false
    } catch {
      err => err.kind() == @io.Closed
    },
  )
  @io.Close::close(sender)
  @io.Close::close(receiver)
  @io.Close::close(listener)
}
