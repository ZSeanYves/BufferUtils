///|
async fn open_file(
  path : StringView,
  mode : @fs.Mode,
  create~ : @fs.CreateMode = OpenExisting,
  regular~ : Bool = false,
) -> @fs.File {
  @platform.check_name(path, "open")
  let file = @fs.open(path, mode~, create_mode=create) catch {
    e => raise runtime_error("open", e, path=path.to_owned())
  }
  if regular && file.kind() != Regular {
    file.close()
    raise @io.io_error(
      InvalidInput,
      "open",
      path=path.to_owned(),
      message="expected a regular file",
    )
  }
  file
}

///|
/// A seekable file with one serialized logical offset. Each operation owns
/// the offset until it has committed the actual byte count.
struct AsyncFile {
  mut handle : @fs.File?
  writable : Bool
  mut pos : Int64
  lock : @async.Mutex
}

///|
pub async fn AsyncFile::open_read(path : StringView) -> AsyncFile {
  {
    handle: Some(open_file(path, ReadOnly, regular=true)),
    writable: false,
    pos: 0,
    lock: @async.Mutex(),
  }
}

///|
pub async fn AsyncFile::create(path : StringView) -> AsyncFile {
  {
    handle: Some(
      open_file(path, ReadWrite, create=CreateOrTruncate, regular=true),
    ),
    writable: true,
    pos: 0,
    lock: @async.Mutex(),
  }
}

///|
fn AsyncFile::file(self : AsyncFile, op : String) -> @fs.File raise @io.IoError {
  guard self.handle is Some(file) else { raise @io.io_error(Closed, op) }
  file
}

///|
fn AsyncFile::at_cursor(
  self : AsyncFile,
  n : Int32,
) -> @fs.FileView raise @io.IoError {
  let file = self.file("file transfer")
  guard n >= 0 && n.to_int64() <= 0x7fffffffffffffffL - self.pos else {
    raise @io.io_error(InvalidInput, "file offset")
  }
  file.at(self.pos)
}

///|
pub impl AsyncRead for AsyncFile with fn read(
  self,
  dst,
  offset~ = 0,
  max_len~ = dst.length() - offset,
) {
  self.lock.acquire()
  defer self.lock.release()
  let n = runtime_read(self.at_cursor(max_len), dst, offset, max_len)
  self.pos += n.to_int64()
  n
}

///|
pub impl AsyncWrite for AsyncFile with fn write(self, src, offset~, len~) {
  self.lock.acquire()
  defer self.lock.release()
  let target = self.at_cursor(len)
  if !self.writable && len > 0 {
    raise @io.io_error(InvalidInput, "write", message="file opened read-only")
  }
  let n = runtime_write(target, src, offset, len)
  self.pos += n.to_int64()
  n
}

///|
/// Sync data to storage. Set only_data to skip unnecessary metadata updates.
pub async fn AsyncFile::sync(
  self : AsyncFile,
  only_data~ : Bool = false,
) -> Unit {
  self.lock.acquire()
  defer self.lock.release()
  self.file("sync").sync(only_data~) catch {
    e => raise runtime_error("sync", e)
  }
}

///|
pub impl AsyncWrite for AsyncFile with fn flush(self) {
  self.sync()
}

///|
pub impl AsyncSeek for AsyncFile with fn seek(self, from) {
  self.lock.acquire()
  defer self.lock.release()
  let file = self.file("seek")
  let size = if from is End(_) {
    file.size() catch {
      e => raise runtime_error("size", e)
    }
  } else {
    0L
  }
  self.pos = from.resolve(current=self.pos, end=size)
  self.pos
}

///|
pub impl AsyncClose for AsyncFile with fn close(self) {
  self.lock.acquire()
  defer self.lock.release()
  if self.handle is Some(file) {
    self.handle = None
    file.close()
  }
}

///|
pub impl AsyncClose for AsyncFile with fn is_closed(self) {
  self.handle is None
}

///|
pub async fn read_file(path : StringView) -> Bytes {
  let file = open_file(path, ReadOnly)
  defer file.close()
  file.read_all() catch {
    e => raise runtime_error("read_file", e, path=path.to_owned())
  }
}

///|
pub async fn write_file(path : StringView, data : BytesView) -> Unit {
  let file = open_file(path, WriteOnly, create=CreateOrTruncate)
  defer file.close()
  file.write(data) catch {
    e => raise runtime_error("write_file", e, path=path.to_owned())
  }
}

///|
#borrow(input, output)
extern "c" fn prepare_destination(
  input : @types.Fd,
  output : @types.Fd,
) -> Int32 = "bu_prepare_destination"

///|
/// Overwrite a distinct regular file in place. A failed or cancelled copy
/// can leave a partial destination. Report completed chunks only.
pub async fn copy_file(
  src : StringView,
  dst : StringView,
  buffer_size~ : Int32 = @io.DEFAULT_CAPACITY,
  on_progress? : (CopyProgress) -> Unit,
) -> CopyProgress {
  guard buffer_size > 0 else { raise @io.io_error(InvalidInput, "copy_file") }
  let input = open_file(src, ReadOnly, regular=true)
  defer input.close()
  let output = open_file(dst, WriteOnly, create=OpenOrCreate, regular=true)
  defer output.close()
  match prepare_destination(input.fd(), output.fd()) {
    0 => ()
    -1 =>
      raise @io.io_error(
        InvalidInput,
        "copy_file",
        message="expected distinct regular files",
      )
    code => raise @platform.error("copy_file", code, path=dst.to_owned())
  }
  { bytes_copied: copy(input, output, buffer_size~, on_progress?), }
}
