///|
/// A fixed buffer with one live interval [start, end). Positions are relative
/// to data, never to the underlying stream. Only commit completed transfers.
pub struct Window {
  mut data : FixedArray[Byte]
  mut start : Int32
  mut end : Int32
}

///|
pub fn Window::new(capacity : Int32) -> Window {
  { data: FixedArray::make(capacity, b'\x00'), start: 0, end: 0, }
}

///|
pub fn Window::len(self : Window) -> Int32 {
  self.end - self.start
}

///|
pub fn Window::spare(self : Window) -> Int32 {
  self.data.length() - self.end
}

///|
pub fn Window::view(self : Window) -> ArrayView[Byte] {
  self.data[self.start:self.end]
}

///|
pub fn Window::reset(self : Window) -> Unit {
  self.start = 0
  self.end = 0
}

///|
/// A reader may need several short reads to satisfy a peek.
pub fn Window::compact(self : Window) -> Unit {
  if self.start != 0 {
    let len = self.len()
    self.data.blit_to(self.data, src_offset=self.start, len~)
    self.start = 0
    self.end = len
  }
}

///|
pub fn Window::commit(self : Window, n : Int32) -> Unit {
  self.end += n
}

///|
pub fn Window::consume(self : Window, n : Int32) -> Unit {
  self.start += n
  if self.start == self.end {
    self.reset()
  }
}

///|
pub fn Window::read(
  self : Window,
  dst : FixedArray[Byte],
  offset : Int32,
  len : Int32,
) -> Int32 {
  let n = self.len().min(len)
  self.data.blit_to(dst, src_offset=self.start, dst_offset=offset, len=n)
  self.consume(n)
  n
}

///|
pub fn Window::append(
  self : Window,
  src : Bytes,
  offset : Int32,
  len : Int32,
) -> Unit {
  self.data.blit_from_bytes(self.end, src, offset, len)
  self.commit(len)
}

///|
/// Rotate the allocation before handing out the old one. MoonBit aliases
/// may continue using the wrapper after an into_parts call.
pub fn Window::take(
  self : Window,
) -> @buffer.SharedBytes raise @buffer.BufferError {
  if self.len() == 0 {
    return @buffer.SharedBytes::new()
  }
  let bytes = @buffer.SharedBytes::unsafe_adopt_fixed_array(
    self.data,
    self.start,
    self.end,
  )
  self.data = FixedArray::make(self.data.length(), b'\x00')
  self.reset()
  bytes
}

///|
/// Length through the first delimiter, or the full view if none is present.
pub fn through(bytes : ArrayView[Byte], delimiter : Byte) -> Int32 {
  for i, b in bytes {
    if b == delimiter {
      return i + 1
    }
  }
  bytes.length()
}
