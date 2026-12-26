///|
priv type Handle

///|
#borrow(h)
extern "c" fn Handle::is_closed(h : Handle) -> Bool = "bu_is_closed"

///|
#borrow(h)
extern "c" fn close_handle(h : Handle) -> Int32 = "bu_close"

///|
fn check(code : Int32, op : String, path : String) -> Unit raise @io.IoError {
  if code != 0 {
    raise @platform.error(op, code, path~)
  }
}

///|
fn Handle::close(self : Handle, path : String) -> Unit raise @io.IoError {
  check(close_handle(self), "close", path)
}

///|
fn c_name(name : String, op : String) -> Bytes raise @io.IoError {
  @platform.check_name(name, op)
  @utf8.encode(name + "\u0000")
}

///|
fn count(n : Int32, op : String, path : String) -> Int32 raise @io.IoError {
  if n < 0 {
    raise @platform.error(op, -n, path~)
  }
  n
}
