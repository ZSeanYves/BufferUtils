///|
test "numeric TCP endpoints agree in both directions, including accept" {
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "localhost",
    listener.local_port(),
  )
  let peer = listener.accept()
  assert_eq(listener.local_addr(), client.peer_addr())
  assert_eq(peer.peer_addr(), client.local_addr())
  assert_eq(client.peer_port(), peer.local_port())
  assert_eq(client.local_addr().family, Ipv4)
  assert_eq(peer.local_addr().host, "127.0.0.1")
  assert_eq(client.read_timeout_ms(), None)
  assert_eq(client.write_timeout_ms(), None)
  client.set_timeouts(1000, 2000)
  assert_eq(client.read_timeout_ms(), Some(1000))
  assert_eq(client.write_timeout_ms(), Some(2000))
  assert_eq(failure(() => client.set_timeouts(-1, 100)).kind, InvalidInput)
  client.set_timeouts(0, 0)
  assert_eq(client.read_timeout_ms(), None)
  @io.Close::close(listener)
  assert_true(@io.Close::is_closed(listener))
  assert_eq(failure(() => listener.accept()).kind, Closed)
  assert_eq(failure(() => listener.local_addr()).kind, Closed)
  @io.Close::close(client)
  @io.Close::close(client)
  assert_true(@io.Close::is_closed(client))
  assert_eq(failure(() => client.write_timeout_ms()).kind, Closed)
  assert_eq(failure(() => client.set_timeouts(0, 0)).kind, Closed)
  assert_eq(failure(() => client.shutdown_both()).kind, Closed)
  peer.shutdown_both()
  @io.Close::close(peer)
}

///|
test "TCP vectors, EOF and write-after-shutdown preserve the opposite direction" {
  let listener = @native.NativeTcpListener::bind("127.0.0.1", 0)
  let client = @native.NativeTcpStream::connect(
    "127.0.0.1",
    listener.local_port(),
  )
  let peer = listener.accept()
  @io.Close::close(listener)
  client.set_timeouts(3000, 3000)
  peer.set_timeouts(3000, 3000)
  let parts = [
    @io.IoSlice::new(b"-abc", 1, 3),
    @io.IoSlice::new(b"", 0, 0),
    @io.IoSlice::new(b"xyz", 0, 2),
  ]
  assert_true(@io.Write::is_write_vectored(client))
  assert_true(@io.Read::is_read_vectored(peer))
  let n = @io.Write::write_vectored(client, parts[:])
  assert_true(n > 0 && n <= 5)
  @io.write_all_bytes(client, b"abcxy", offset=n)
  @io.Write::flush(client)
  client.shutdown_write()
  client.shutdown_write()
  assert_true(failure(() => @io.Write::write(client, b"!", 0, 1)).raw_code > 0)
  assert_true(
    failure(() => @io.Write::write_vectored(client, parts[:])).raw_code > 0,
  )
  let dst = FixedArray::make(7, b'_')
  let scatter = [@io.IoSliceMut::new(dst, 1, 2), @io.IoSliceMut::new(dst, 3, 3)]
  let got = @io.Read::read_vectored(peer, scatter[:])
  assert_true(got > 0 && got <= 5)
  @io.Read::read_exact(peer, dst.mut_view(start=1 + got, end=6))
  assert_eq(dst.unsafe_reinterpret_as_bytes(), b"_abcxy_")
  assert_eq(@io.Read::read(peer, dst, 0, 1), 0)
  @io.write_all_bytes(peer, b"ok")
  peer.shutdown_write()
  assert_eq(@io.read_to_shared_bytes(client).to_bytes(), b"ok")
  client.shutdown_read()
  @io.Close::close(client)
  @io.Close::close(peer)
  assert_eq(
    failure(() => @io.Read::read_vectored(peer, scatter[:])).kind,
    Closed,
  )
  assert_eq(
    failure(() => @io.Write::write_vectored(client, parts[:])).kind,
    Closed,
  )
}

///|
test "reject embedded NUL and port overflow before DNS or socket creation" {
  assert_eq(
    failure(() => @native.NativeTcpStream::connect("localhost\u0000more", 80)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @native.NativeTcpListener::bind("127.0.0.1", 65536)).kind,
    InvalidInput,
  )
  assert_eq(
    failure(() => @native.NativeTcpStream::connect("localhost", -1)).kind,
    InvalidInput,
  )
}

///|
test "IPv6 listener returns an IPv6 address when the loopback interface is available" {
  let listener = @native.NativeTcpListener::bind("::1", 0) catch {
    e =>
      if e.kind() == AddressNotAvailable || e.kind() == Unsupported {
        return
      } else {
        raise e
      }
  }
  let address = listener.local_addr()
  assert_eq(address.family, Ipv6)
  assert_eq(address.host, "::1")
  assert_true(address.port > 0)
  @io.Close::close(listener)
}
