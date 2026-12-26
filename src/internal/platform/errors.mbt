///|
extern "c" fn classify(code : Int32) -> Int32 = "bu_error_class"

///|
pub fn kind(code : Int32) -> @io.IoErrorKind {
  match classify(code) {
    1 => NotFound
    2 => AlreadyExists
    3 => PermissionDenied
    4 => InvalidInput
    5 => Closed
    6 => Interrupted
    7 => WouldBlock
    8 => TimedOut
    9 => ConnectionRefused
    10 => ConnectionReset
    11 => BrokenPipe
    12 => NotConnected
    13 => AddressInUse
    14 => AddressNotAvailable
    15 => StorageFull
    16 => OutOfMemory
    17 => Unsupported
    18 => NotSeekable
    _ => Backend
  }
}

///|
pub fn error(op : String, code : Int32, path~ : String = "") -> @io.IoError {
  @io.io_error(kind(code), op, path~, raw_code=code, message="OS error \{code}")
}

///|
/// An embedded NUL would silently select a different path or network host.
pub fn check_name(name : StringView, op : String) -> Unit raise @io.IoError {
  if name.is_empty() || name.contains("\u0000") {
    raise @io.io_error(InvalidInput, op)
  }
}

///|
pub fn check_port(port : Int32) -> Unit raise @io.IoError {
  guard port >= 0 && port <= 65535 else {
    raise @io.io_error(InvalidInput, "port")
  }
}
