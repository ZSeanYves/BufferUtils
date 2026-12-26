///|
/// File access flags. Creation, truncation and appending require write
/// access. Exclusive creation fails if the destination already exists.
pub(all) struct NativeOpenOptions {
  read : Bool
  write : Bool
  append : Bool
  create : Bool
  truncate : Bool
  create_new : Bool
}

///|
pub fn NativeOpenOptions::new() -> NativeOpenOptions {
  {
    read: false,
    write: false,
    append: false,
    create: false,
    truncate: false,
    create_new: false,
  }
}

///|
pub fn NativeOpenOptions::read() -> NativeOpenOptions {
  { ..NativeOpenOptions::new(), read: true, }
}

///|
pub fn NativeOpenOptions::write() -> NativeOpenOptions {
  { ..NativeOpenOptions::new(), write: true, }
}

///|
pub fn NativeOpenOptions::read_write() -> NativeOpenOptions {
  { ..NativeOpenOptions::write(), read: true, }
}

///|
pub fn NativeOpenOptions::write_append() -> NativeOpenOptions {
  { ..NativeOpenOptions::write(), append: true, create: true, }
}

///|
pub fn NativeOpenOptions::write_truncate() -> NativeOpenOptions {
  { ..NativeOpenOptions::write(), truncate: true, create: true, }
}

///|
pub fn NativeOpenOptions::write_create_new() -> NativeOpenOptions {
  { ..NativeOpenOptions::write(), create_new: true, }
}

///|
fn NativeOpenOptions::flags(
  self : NativeOpenOptions,
) -> Int32 raise @io.IoError {
  if (
      !self.write &&
      (
        !self.read ||
        self.truncate ||
        self.append ||
        self.create ||
        self.create_new
      )
    ) ||
    (self.truncate && self.append) {
    raise @io.io_error(
      InvalidInput,
      "open",
      message="conflicting file access modes",
    )
  }
  self.read.to_int() +
  2 * self.write.to_int() +
  4 * self.append.to_int() +
  8 * self.create.to_int() +
  16 * self.truncate.to_int() +
  32 * self.create_new.to_int()
}

///|
#borrow(name, status)
extern "c" fn open_file(
  name : Bytes,
  flags : Int32,
  status : FixedArray[Int32],
) -> Handle = "bu_file_open"

///|
#borrow(h)
extern "c" fn seek_file(h : Handle, offset : Int64, origin : Int32) -> Int64 = "bu_seek"

///|
#borrow(h)
extern "c" fn sync_file(h : Handle, data_only : Bool) -> Int32 = "bu_sync"

///|
/// Blocking file. The raw descriptor is owned by the handle and never escapes.
struct NativeFile {
  path : String
  handle : Handle
  access : NativeOpenOptions
}

///|
pub fn NativeFile::open(
  path : String,
  options : NativeOpenOptions,
) -> NativeFile raise @io.IoError {
  let status : FixedArray[Int32] = [0]
  let handle = open_file(c_name(path, "open"), options.flags(), status)
  check(status[0], "open", path)
  { path, handle, access: options, }
}

///|
pub fn NativeFile::create(path : String) -> NativeFile raise @io.IoError {
  NativeFile::open(path, NativeOpenOptions::write_truncate())
}

///|
pub fn NativeFile::open_read(path : String) -> NativeFile raise @io.IoError {
  NativeFile::open(path, NativeOpenOptions::read())
}

///|
pub fn NativeFile::append(path : String) -> NativeFile raise @io.IoError {
  NativeFile::open(path, NativeOpenOptions::write_append())
}

///|
pub fn NativeFile::path(self : NativeFile) -> String {
  self.path
}

///|
fn NativeFile::reader(self : NativeFile) -> Handle raise @io.IoError {
  guard self.access.read else {
    raise @io.io_error(InvalidInput, "read", path=self.path)
  }
  self.handle
}

///|
fn NativeFile::writer(self : NativeFile) -> Handle raise @io.IoError {
  guard self.access.write else {
    raise @io.io_error(InvalidInput, "write", path=self.path)
  }
  self.handle
}

///|
pub impl @io.Seek for NativeFile with fn seek(self, from) {
  let (offset, origin) = match from {
    Start(x) => (x, 0)
    Current(x) => (x, 1)
    End(x) => (x, 2)
  }
  let result = seek_file(self.handle, offset, origin)
  if result < 0 {
    raise @platform.error("seek", (-result).to_int(), path=self.path)
  }
  result
}

///|
/// An unbuffered file has no userspace bytes to flush. Use sync_all or
/// sync_data to ask the OS to persist written data.
pub impl @io.Write for NativeFile with fn flush(_) {
  ()
}

///|
pub fn NativeFile::sync_all(self : NativeFile) -> Unit raise @io.IoError {
  check(sync_file(self.handle, false), "sync_all", self.path)
}

///|
pub fn NativeFile::sync_data(self : NativeFile) -> Unit raise @io.IoError {
  check(sync_file(self.handle, true), "sync_data", self.path)
}

///|
pub impl @io.Close for NativeFile with fn is_closed(self) {
  self.handle.is_closed()
}

///|
pub impl @io.Close for NativeFile with fn close(self) {
  self.handle.close(self.path)
}
