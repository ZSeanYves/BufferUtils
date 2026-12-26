///|
/// A minimal external sink forces the default scalar implementations.
priv struct Collector(@buffer.BytesMut)

///|
impl BufMut for Collector with fn remaining_mut(self) {
  self.0.remaining_mut()
}

///|
impl BufMut for Collector with fn reserve(self, n) {
  self.0.reserve(n)
}

///|
impl BufMut for Collector with fn put_byte(self, b) {
  self.0.put_byte(b)
}

///|
impl BufMut for Collector with fn put_slice(self, s) {
  self.0.put_slice(s)
}

///|
impl BufMut for Collector with fn freeze(self) {
  self.0.freeze()
}

///|
fn[W : @buffer.BufMut] packet(out : W) -> @buffer.SharedBytes raise {
  out.reserve(64)
  assert_true(out.has_remaining_mut())
  assert_true(out.remaining_mut() >= 64)
  out.put_byte(0)
  out.put_i8(-128)
  out.put_u16_be(0x0102U.to_uint16())
  out.put_u16_le(0x0102U.to_uint16())
  out.put_i16_be(Int16::from_int(-2))
  out.put_i16_le(Int16::from_int(-2))
  out.put_i32_be(-3)
  out.put_i32_le(-3)
  out.put_u32_be(0x81234567U)
  out.put_u32_le(0x81234567U)
  out.put_i64_be(-4L)
  out.put_i64_le(-4L)
  out.put_u64_be(0x0123456789abcdefUL)
  out.put_u64_le(0x0123456789abcdefUL)
  out.put_f32_be(-1.25)
  out.put_f32_le(7.5)
  out.put_f64_be(12.125)
  out.put_f64_le(-4.5)
  out.freeze()
}

///|
fn[B : @buffer.Buf] parse(input : B) -> Unit raise {
  assert_eq(input.get_u8(), 0)
  assert_eq(input.get_i8(), -128)
  assert_eq(input.get_u16_be().to_int(), 258)
  assert_eq(input.get_u16_le().to_int(), 258)
  assert_eq(input.get_i16_be().to_int(), -2)
  assert_eq(input.get_i16_le().to_int(), -2)
  assert_eq(input.get_i32_be(), -3)
  assert_eq(input.get_i32_le(), -3)
  assert_eq(input.get_u32_be(), 0x81234567U)
  assert_eq(input.get_u32_le(), 0x81234567U)
  assert_eq(input.get_i64_be(), -4L)
  assert_eq(input.get_i64_le(), -4L)
  assert_eq(input.get_u64_be(), 0x0123456789abcdefUL)
  assert_eq(input.get_u64_le(), 0x0123456789abcdefUL)
  assert_eq(input.get_f32_be(), -1.25)
  assert_eq(input.get_f32_le(), 7.5)
  assert_eq(input.get_f64_be(), 12.125)
  assert_eq(input.get_f64_le(), -4.5)
  assert_false(input.has_remaining())
}

///|
test "wire representation and typed reads at every split point" {
  let wire = packet(@buffer.BytesMut::new())
  assert_eq(wire, packet(Collector(@buffer.BytesMut::new())))
  assert_eq(
    wire.prefix(10).to_bytes(),
    b"\x00\x80\x01\x02\x02\x01\xff\xfe\xfe\xff",
  )
  parse(wire.cursor())
  for i in 0..<=wire.len() {
    let split = wire.split_at(i)
    let stream = @buffer.BufChain::new(
      split.prefix().cursor(),
      split.suffix().cursor(),
    )
    let limited = @buffer.BufTake::new(stream, wire.len())
    parse(limited)
    assert_eq(limited.limit(), 0)
    assert_true(@buffer.Buf::chunk(limited).is_empty())
    let (a, b) = limited.into_inner().into_parts()
    assert_true(a.is_empty() && b.is_empty())
  }
}

///|
test "failed reads are atomic across segmentation, limits and UTF-8" {
  let parts = @buffer.SegmentedBuf::new()
  for bytes in [b"", b"ab", b"cd", b"efg"] {
    parts.push(@buffer.SharedBytes::from_bytes(bytes))
  }
  assert_true(rejected(() => @buffer.Buf::get_u64_le(parts)) is Underflow(8, 7))
  assert_eq(parts.remaining(), 7)
  assert_eq(parts.copy_to_bytes(5).to_bytes(), b"abcde")
  let c = @buffer.BytesCursor::new(parts.chunk())
  let chain = @buffer.BufChain::new(
    c,
    @buffer.SharedBytes::from_bytes(b"h").cursor(),
  )
  assert_true(rejected(() => @buffer.Buf::advance(chain, 4)) is Underflow(4, 3))
  assert_true(
    rejected(() => @buffer.BufTake::new(chain, -1)) is InvalidRange(_),
  )
  let limited = @buffer.BufTake::new(chain, 1)
  assert_true(
    rejected(() => @buffer.Buf::advance(limited, 2)) is Underflow(2, 1),
  )
  assert_eq(c.position(), 0)
  assert_eq(@buffer.Buf::get_u8(limited), b'f')
  assert_eq(c.into_remaining().to_bytes(), b"g")
  let reader = @buffer.SharedBytes::from_bytes(b"\xf0\x9f\x8c\x99\xff").cursor()
  assert_true(rejected(() => reader.get_utf8(3)) is InvalidUtf8)
  assert_eq(reader.get_utf8(4), "🌙")
  assert_true(rejected(() => reader.split_to(2)) is Underflow(2, 1))
  let dst = FixedArray::make(3, b'_')
  assert_true(
    rejected(() => reader.copy_to_fixed(dst, 1, 0x7fffffff)) is InvalidRange(_),
  )
  assert_eq(reader.copy_to_fixed(dst, 1, 2), 1)
  assert_eq(dst[:], [b'_', b'\xff', b'_'])
  assert_true(reader.remaining_bytes().is_empty())
}

///|
test "segmented reads coalesce neighbors while preserving independent owners" {
  let q = @buffer.SegmentedBuf::new()
  let src = @buffer.SharedBytes::from_bytes(b"-abcdef-"[1:7])
  q.push(src.prefix(3))
  q.push(src.suffix(3))
  assert_eq(q.chunk(), src)
  assert_true(
    physical_equal(q.chunk().as_bytes_view().data(), src.as_bytes_view().data()),
  )
  q.advance(1)
  assert_eq(q.chunk().to_bytes(), b"bcdef")
  q.advance(5)
  assert_true(q.chunk().is_empty())
}
