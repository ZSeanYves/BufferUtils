///|
priv type Region

///|
#borrow(name, length)
extern "c" fn map_open(name : Bytes, length : FixedArray[Int32]) -> Region = "bu_map_open"

///|
#borrow(r)
extern "c" fn map_at(r : Region, index : Int32) -> Byte = "bu_map_at"

///|
#borrow(r)
extern "c" fn map_find(
  r : Region,
  start : Int32,
  len : Int32,
  value : Byte,
) -> Int32 = "bu_map_find"

///|
#borrow(r, dst)
extern "c" fn map_copy(
  r : Region,
  start : Int32,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Unit = "bu_map_copy"

///|
#borrow(h, r)
extern "c" fn map_write(
  h : Handle,
  r : Region,
  start : Int32,
  len : Int32,
) -> Int32 = "bu_map_write"

///|
/// Read-only mapped view. Keep the underlying file stable until the last
/// view closes. External truncation can cause an OS fault on access.
struct MappedBytes {
  path : String
  mut owner : Region?
  start : Int32
  size : Int32
  mut position : Int32
}

///|
/// Map a regular file up to 2^31 - 1 bytes long. Empty files are valid.
///
/// ```mbt check
/// async test {
///   let dir = @fs.tmpdir(prefix="mapped")
///   defer @fs.remove(dir, recursive=true)
///   let path = dir + "/record"
///   @fs.write_binary(path, b"ab|cd")
///   let file = @native.MappedBytes::open(path)
///   let head = file.slice(0, file.find_byte(b'|'))
///   @io.Close::close(file)
///   assert_eq(head.copy_range(0, head.len()), b"ab")
///   @io.Close::close(head)
/// }
/// ```
pub fn MappedBytes::open(path : String) -> MappedBytes raise @io.IoError {
  let result : FixedArray[Int32] = [0]
  let region = map_open(c_name(path, "mmap"), result)
  let size = count(result[0], "mmap", path)
  { path, owner: Some(region), start: 0, size, position: 0, }
}

///|
pub fn MappedBytes::len(self : MappedBytes) -> Int32 {
  if self.owner is None {
    0
  } else {
    self.size
  }
}

///|
pub fn MappedBytes::remaining(self : MappedBytes) -> Int32 {
  if self.owner is None {
    0
  } else {
    self.size - self.position
  }
}

///|
fn MappedBytes::region(self : MappedBytes) -> Region raise @io.IoError {
  guard self.owner is Some(region) else {
    raise @io.io_error(Closed, "mmap", path=self.path)
  }
  region
}

///|
fn MappedBytes::range(
  self : MappedBytes,
  offset : Int32,
  len : Int32,
) -> Region raise @io.IoError {
  let owner = self.region()
  @io.check_range(self.size, offset, len, "mmap")
  owner
}

///|
/// Share a region starting at a view-relative byte index. The second
/// argument is a length. The new view starts with its own cursor at zero.
pub fn MappedBytes::slice(
  self : MappedBytes,
  start : Int32,
  length : Int32,
) -> MappedBytes raise @io.IoError {
  let owner = self.range(start, length)
  {
    path: self.path,
    owner: Some(owner),
    start: self.start + start,
    size: length,
    position: 0,
  }
}

///|
pub fn MappedBytes::read_byte_at(
  self : MappedBytes,
  index : Int32,
) -> Byte raise @io.IoError {
  map_at(self.range(index, 1), self.start + index)
}

///|
/// Search the entire view independently of the cursor. Return -1 on a miss.
pub fn MappedBytes::find_byte(
  self : MappedBytes,
  value : Byte,
) -> Int32 raise @io.IoError {
  map_find(self.region(), self.start, self.size, value)
}

///|
pub fn MappedBytes::copy_range(
  self : MappedBytes,
  start : Int32,
  length : Int32,
) -> Bytes raise @io.IoError {
  let region = self.range(start, length)
  let data = FixedArray::make(length, b'\x00')
  map_copy(region, self.start + start, data, 0, length)
  data.unsafe_reinterpret_as_bytes()
}

///|
pub impl @io.Read for MappedBytes with fn read(self, dst, offset, len) {
  let region = self.region()
  @io.check_range(dst.length(), offset, len, "mmap.read")
  let n = self.remaining().min(len)
  map_copy(region, self.start + self.position, dst, offset, n)
  self.position += n
  n
}

///|
pub impl @io.Seek for MappedBytes with fn seek(self, from) {
  ignore(self.region())
  let pos = from.resolve(
    current=self.position.to_int64(),
    end=self.size.to_int64(),
  )
  if pos > self.size.to_int64() {
    raise @io.io_error(InvalidInput, "mmap.seek", path=self.path)
  }
  self.position = pos.to_int()
  pos
}

///|
pub impl @io.Close for MappedBytes with fn close(self) {
  self.owner = None
}

///|
pub impl @io.Close for MappedBytes with fn is_closed(self) {
  self.owner is None
}

///|
fn MappedBytes::send(
  self : MappedBytes,
  h : Handle,
  offset : Int32,
  len : Int32,
  path : String,
) -> Int32 raise @io.IoError {
  let region = self.range(offset, len)
  count(map_write(h, region, self.start + offset, len), "write_mapped", path)
}

///|
/// Write a mapped range to a different file without advancing the source
/// cursor. Retry a short write at the first unsent offset.
pub fn NativeFile::write_mapped(
  self : NativeFile,
  source : MappedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Int32 raise @io.IoError {
  source.send(self.writer(), offset, len, self.path)
}

///|
/// Send a mapped range directly from its backing without moving its cursor.
pub fn NativeTcpStream::write_mapped(
  self : NativeTcpStream,
  source : MappedBytes,
  offset~ : Int32 = 0,
  len~ : Int32 = source.len() - offset,
) -> Int32 raise @io.IoError {
  source.send(self.handle, offset, len, self.host)
}
