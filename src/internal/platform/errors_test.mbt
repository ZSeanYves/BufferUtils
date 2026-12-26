///|
fn windows_codes() -> Array[(Int32, @io.IoErrorKind)] {
  // Win32 file errors and Winsock errors share the raw-code field.
  [
    (2, NotFound),
    (183, AlreadyExists),
    (5, PermissionDenied),
    (87, InvalidInput),
    (6, Closed),
    (995, Interrupted),
    (10035, WouldBlock),
    (10060, TimedOut),
    (10061, ConnectionRefused),
    (10054, ConnectionReset),
    (109, BrokenPipe),
    (10057, NotConnected),
    (10048, AddressInUse),
    (10049, AddressNotAvailable),
    (112, StorageFull),
    (8, OutOfMemory),
    (50, Unsupported),
    (25, NotSeekable),
    (-1, Backend),
  ]
}

///|
fn error_codes() -> Array[(Int32, @io.IoErrorKind)] {
  let codes : Array[(Int32, @io.IoErrorKind)] = [
    (2, NotFound),
    (17, AlreadyExists),
    (13, PermissionDenied),
    (22, InvalidInput),
    (9, Closed),
    (4, Interrupted),
    (32, BrokenPipe),
    (28, StorageFull),
    (12, OutOfMemory),
    (29, NotSeekable),
    (-1, Backend),
  ]
  match @async.platform {
    Windows => windows_codes()
    MacOS =>
      codes +
      [
        (35, WouldBlock),
        (60, TimedOut),
        (61, ConnectionRefused),
        (54, ConnectionReset),
        (57, NotConnected),
        (48, AddressInUse),
        (49, AddressNotAvailable),
        (45, Unsupported),
      ]
    Linux =>
      codes +
      [
        (11, WouldBlock),
        (110, TimedOut),
        (111, ConnectionRefused),
        (104, ConnectionReset),
        (107, NotConnected),
        (98, AddressInUse),
        (99, AddressNotAvailable),
        (95, Unsupported),
      ]
    @types.Platform::.. => codes
  }
}

///|
test "native errors retain the OS code and resource that failed" {
  for (code, expected) in error_codes() {
    let error = @platform.error("open", code, path="input")
    assert_eq(error.kind(), expected)
    assert_eq(error.details().raw_code, code)
    assert_eq(error.path(), "input")
    assert_eq(error.operation(), "open")
  }
}
