///|
#warnings("-result_error_return")
fn[T] capture_buffer_result(
  f : () -> T raise @buffer.BufferError,
) -> Result[T, @buffer.BufferError] {
  try f() |> Ok catch {
    error => Err(error)
  }
}

///|
test "immutable bytes slices share storage and cursors advance independently" {
  let bytes = @buffer.SharedBytes::from_array(
    [b'a', b'b', b'c', b'd', b'e', b'f'][:],
  )
  let cloned = bytes.clone()
  let split = bytes.split_at(3)
  let prefix = split.prefix()
  let suffix = split.suffix()
  assert_eq(prefix.view(), [b'a', b'b', b'c'])
  assert_eq(suffix.view(), [b'd', b'e', b'f'])
  let cursor = prefix.cursor()
  cursor.advance(1)
  assert_eq(cursor.remaining_bytes().view(), [b'b', b'c'])
  assert_eq(prefix.view(), [b'a', b'b', b'c'])
  assert_eq(cloned.view(), [b'a', b'b', b'c', b'd', b'e', b'f'])
}

///|
test "SharedBytes ranges and cursor ownership remain independent" {
  let bytes = @buffer.SharedBytes::from_array([b'a', b'b', b'c', b'd'][:])
  assert_eq(bytes.slice(0, bytes.len()), bytes)
  assert_eq(bytes.prefix(0).to_bytes(), b"")
  assert_eq(bytes.suffix(bytes.len()).to_bytes(), b"")
  assert_eq(bytes.slice(1, 3).slice(1, 2).to_bytes(), b"c")

  let first = bytes.cursor()
  let second = bytes.cursor()
  assert_eq(first.position(), 0)
  assert_eq(first.split_to(2).to_bytes(), b"ab")
  assert_eq(first.position(), 2)
  assert_eq(first.into_remaining().to_bytes(), b"cd")
  assert_eq(second.remaining_bytes(), bytes)
}

///|
test "bytes copy_to writes into a caller-owned subview" {
  let bytes = @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:])
  let cursor = bytes.cursor()
  let dst = Array::make(5, b'-')
  assert_eq(cursor.copy_to(dst.mut_view(start=1, end=3)), 2)
  assert_eq(dst, [b'-', b'a', b'b', b'-', b'-'])
  assert_eq(cursor.remaining_bytes().view(), [b'c'])
  assert_eq(bytes.view(), [b'a', b'b', b'c'])
}

///|
test "bytes copy_to_fixed uses a bounded bulk destination" {
  let bytes = @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:])
  let cursor = bytes.cursor()
  let destination = FixedArray::make(5, b'-')
  assert_eq(cursor.copy_to_fixed(destination, 1, 2), 2)
  assert_eq(destination.unsafe_reinterpret_as_bytes(), b"-ab--")
  assert_eq(cursor.remaining_bytes().view(), [b'c'])
  assert_eq(
    capture_buffer_result(() => cursor.copy_to_fixed(destination, 5, 1))
    is Err(@buffer.BufferError::InvalidRange(_)),
    true,
  )
  assert_eq(cursor.remaining_bytes().view(), [b'c'])
  assert_eq(
    capture_buffer_result(() => cursor.get_u16_be())
    is Err(@buffer.BufferError::Underflow(_, _)),
    true,
  )
}

///|
test "sliced integer reads accept every byte alignment" {
  let data = Bytes::makei(16, i => (i + 1).to_byte())
  let shared = @buffer.SharedBytes::from_bytes(data[:])
  for offset in 0..<8 {
    let range = shared.slice(offset, offset + 8)
    let base = offset.to_uint64() * 0x0101010101010101UL
    assert_eq(range.cursor().get_u64_be(), 0x0102030405060708UL + base)
    assert_eq(range.cursor().get_u64_le(), 0x0807060504030201UL + base)
    assert_eq(range.cursor().get_u32_be(), 0x01020304U + base.to_uint())
    assert_eq(range.cursor().get_u32_le(), 0x04030201U + base.to_uint())
    assert_eq(range.cursor().get_u16_be().to_int(), 0x0102 + offset * 257)
    assert_eq(range.cursor().get_u16_le().to_int(), 0x0201 + offset * 257)
  }
}

///|
test "typed integer helpers round trip both endian orders" {
  let mutable = @buffer.BytesMut::new()
  mutable.put_u16_be(0x1234U.to_uint16())
  mutable.put_u16_le(0x5678U.to_uint16())
  mutable.put_u32_be(0x89ABCDEFU)
  mutable.put_u32_le(0x01234567U)
  mutable.put_u64_be(0x0123456789ABCDEFUL)
  mutable.put_u64_le(0xFEDCBA9876543210UL)
  let cursor = mutable.freeze().cursor()
  assert_eq(cursor.get_u16_be(), 0x1234U.to_uint16())
  assert_eq(cursor.get_u16_le(), 0x5678U.to_uint16())
  assert_eq(cursor.get_u32_be(), 0x89ABCDEFU)
  assert_eq(cursor.get_u32_le(), 0x01234567U)
  assert_eq(cursor.get_u64_be(), 0x0123456789ABCDEFUL)
  assert_eq(cursor.get_u64_le(), 0xFEDCBA9876543210UL)
  assert_eq(cursor.remaining(), 0)
}

///|
test "invalid UTF-8 does not advance the cursor" {
  let cursor = @buffer.SharedBytes::from_array([(255).to_byte(), b'a'][:]).cursor()
  let result = capture_buffer_result(() => cursor.get_utf8(1))
  assert_eq(result is Err(@buffer.BufferError::InvalidUtf8), true)
  assert_eq(cursor.remaining(), 2)
}

///|
test "UTF-8 append and decode use exact byte boundaries" {
  let mutable = @buffer.BytesMut::new(capacity=1)
  mutable.put_utf8("MoonBit 月")
  let cursor = mutable.freeze().cursor()
  inspect(cursor.get_utf8(cursor.remaining()), content="MoonBit 月")
}

///|
test "freeze and split are zero-copy until a mutation" {
  let mutable = @buffer.BytesMut::from_array([b'a', b'b', b'c', b'd'][:])
  let frozen = mutable.freeze()
  mutable.put_byte(b'e')
  assert_eq(frozen.view(), [b'a', b'b', b'c', b'd'])
  assert_eq(mutable.view(), [b'a', b'b', b'c', b'd', b'e'])
}

///|
test "mutable split siblings detach on mutation" {
  let mutable = @buffer.BytesMut::from_array([b'a', b'b', b'c', b'd'][:])
  let suffix = mutable.split_to(2)
  suffix.put_byte(b'x')
  assert_eq(mutable.view(), [b'c', b'd'])
  assert_eq(suffix.view(), [b'a', b'b', b'x'])
}

///|
test "capacity limit rejects growth without changing contents" {
  let mutable = @buffer.BytesMut::new(capacity=2, max_capacity=3)
  mutable.put_slice([b'a', b'b'][:])
  let result = capture_buffer_result(() => mutable.put_slice([b'c', b'd'][:]))
  assert_eq(result is Err(@buffer.BufferError::CapacityOverflow(_, _)), true)
  assert_eq(mutable.view(), [b'a', b'b'])
}

///|
fn bytes_mut_model_holds(seed : UInt32, steps : Int32) -> Bool {
  try {
    let mutable = @buffer.BytesMut::new(max_capacity=20000)
    let model : Array[Byte] = []
    let mut state = seed
    for _ in 0..<steps {
      state = state * 1664525U + 1013904223U
      match state % 4 {
        0 => {
          let value = (state >> 8).to_byte()
          mutable.put_byte(value)
          model.push(value)
        }
        1 =>
          if !model.is_empty() {
            let length = (state % (model.length() + 1).reinterpret_as_uint()).reinterpret_as_int()
            mutable.truncate(length)
            model.truncate(length)
          }
        2 => {
          let frozen = mutable.freeze()
          if frozen.view() != model {
            return false
          }
        }
        _ =>
          if !model.is_empty() {
            let count = (state % (model.length() + 1).reinterpret_as_uint()).reinterpret_as_int()
            let prefix = mutable.split_to(count)
            if prefix.view() != model[0:count] {
              return false
            }
            let remaining = model.length() - count
            for i in 0..<remaining {
              model[i] = model[count + i]
            }
            model.resize(remaining, (0).to_byte())
            prefix.put_byte((state >> 16).to_byte())
          }
      }
      if mutable.view() != model {
        return false
      }
    }
    true
  } catch {
    _ => false
  }
}

///|
test "BytesMut fixed-seed model is replayable across 10000 operations" {
  let seed = 0xC0FFEEU
  let steps = 10000
  if !bytes_mut_model_holds(seed, steps) {
    let mut low = 1
    let mut high = steps
    while low < high {
      let middle = low + (high - low) / 2
      if bytes_mut_model_holds(seed, middle) {
        low = middle + 1
      } else {
        high = middle
      }
    }
    fail("BytesMut model failed: seed=0xC0FFEE minimal_prefix=\{low}")
  }
}

///|
fn shared_bytes_model_holds(seed : UInt32, steps : Int32) -> Bool {
  try {
    let initial = Array::make(4096, (0).to_byte())
    for i in 0..<initial.length() {
      initial[i] = ((i * 37 + 11) % 256).to_byte()
    }
    let mut bytes = @buffer.SharedBytes::from_array(initial[:])
    let model = initial.copy()
    let mut state = seed
    for _ in 0..<steps {
      state = state * 1664525U + 1013904223U
      let length = model.length()
      let at = if length == 0 {
        0
      } else {
        (state % (length + 1).reinterpret_as_uint()).reinterpret_as_int()
      }
      match state % 6 {
        0 => {
          bytes = bytes.suffix(at)
          let remaining = length - at
          for i in 0..<remaining {
            model[i] = model[i + at]
          }
          model.resize(remaining, (0).to_byte())
        }
        1 => {
          bytes = bytes.prefix(at)
          model.truncate(at)
        }
        2 => {
          let split = bytes.split_at(at)
          let prefix = split.prefix()
          let suffix = split.suffix()
          if suffix.view() != model[at:] {
            return false
          }
          bytes = prefix
          model.truncate(at)
        }
        3 => {
          let split = bytes.split_at(at)
          let prefix = split.prefix()
          let suffix = split.suffix()
          if prefix.view() != model[0:at] {
            return false
          }
          bytes = suffix
          let remaining = length - at
          for i in 0..<remaining {
            model[i] = model[i + at]
          }
          model.resize(remaining, (0).to_byte())
        }
        4 => {
          let clone = bytes.clone()
          let slice = bytes.slice(at, length)
          if clone.view() != model || slice.view() != model[at:] {
            return false
          }
        }
        _ => {
          bytes = bytes.prefix(0)
          model.truncate(0)
        }
      }
      if bytes.view() != model {
        return false
      }
    }
    true
  } catch {
    _ => false
  }
}

///|
test "SharedBytes fixed-seed model is replayable across 10000 operations" {
  let seed = 0x51A4EDU
  let steps = 10000
  if !shared_bytes_model_holds(seed, steps) {
    let mut low = 1
    let mut high = steps
    while low < high {
      let middle = low + (high - low) / 2
      if shared_bytes_model_holds(seed, middle) {
        low = middle + 1
      } else {
        high = middle
      }
    }
    fail("SharedBytes model failed: seed=0x51A4ED minimal_prefix=\{low}")
  }
}

///|
test "SharedBytes basic helpers and bounds errors are stable" {
  let empty = @buffer.SharedBytes::new()
  assert_eq(empty.len(), 0)
  assert_eq(empty.is_empty(), true)
  assert_eq(empty.to_array(), [])
  let empty_cursor = empty.cursor()
  assert_eq(
    capture_buffer_result(() => empty_cursor.get_u8()) is Err(Underflow(_, _)),
    true,
  )

  let bytes = @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:])
  assert_eq(bytes.prefix(3).view(), [b'a', b'b', b'c'])
  assert_eq(
    capture_buffer_result(() => bytes.slice(-1, 1)) is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => bytes.split_at(4)) is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => bytes.cursor().advance(4))
    is Err(Underflow(_, _)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => bytes.cursor().get_utf8(4))
    is Err(Underflow(_, _)),
    true,
  )
}

///|
test "SharedBytes safe fixed-array construction copies the selected range" {
  let backing = FixedArray::make(4, b'x')
  let adopted = @buffer.SharedBytes::from_fixed_array(backing, 1, 3)
  assert_eq(adopted.to_bytes(), b"xx")
  backing[1] = b'z'
  assert_eq(adopted.to_bytes(), b"xx")
  assert_eq(
    capture_buffer_result(() => {
      @buffer.SharedBytes::from_fixed_array(backing, -1, 2)
    })
    is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => {
      @buffer.SharedBytes::from_fixed_array(backing, 3, 2)
    })
    is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => {
      @buffer.SharedBytes::from_fixed_array(backing, 0, 5)
    })
    is Err(InvalidRange(_)),
    true,
  )
  let empty = @buffer.SharedBytes::from_fixed_array(backing, 2, 2)
  assert_eq(empty.is_empty(), true)
}

///|
test "SharedBytes unsafe adoption and visible content traits are explicit" {
  let backing = FixedArray::from_array([b'a', b'b', b'c'][:])
  let adopted = @buffer.SharedBytes::unsafe_adopt_fixed_array(backing, 0, 3)
  backing[0] = b'z'
  assert_eq(adopted.to_bytes(), b"zbc")
  let same = @buffer.SharedBytes::from_array([b'z', b'b', b'c'][:])
  assert_eq(adopted, same)
  assert_eq(
    Compare::compare(adopted, @buffer.SharedBytes::from_array([b'z', b'c'][:])),
    -1,
  )
  assert_eq(Compare::compare(adopted, same), 0)
  assert_eq(
    Compare::compare(adopted, @buffer.SharedBytes::from_array([b'y'][:])),
    1,
  )
  assert_eq(adopted.slice(0, adopted.len()), same)
  inspect(Repr(adopted), content="<SharedBytes: [0x7a, 0x62, 0x63]>")
  let split = adopted.split_at(1)
  let (prefix, suffix) = split.into_parts()
  assert_eq(prefix.to_bytes(), b"z")
  assert_eq(suffix.to_bytes(), b"bc")
  assert_eq(suffix.prefix(1).to_bytes(), b"b")
  assert_true(suffix.prefix(0).is_empty())
}

///|
test "BytesMut zeroed extend and visible content traits" {
  let mutable = @buffer.BytesMut::zeroed(3, max_capacity=6)
  assert_eq(mutable.view(), [b'\x00', b'\x00', b'\x00'])
  assert_true(mutable.has_remaining_mut())
  mutable.with_writable(view => {
    view[0] = b'a'
    view[1] = b'b'
    view[2] = b'c'
  })
  mutable.extend_from_within(1, 3)
  assert_eq(mutable.view(), [b'a', b'b', b'c', b'b', b'c'])
  assert_eq(
    mutable,
    @buffer.BytesMut::from_array([b'a', b'b', b'c', b'b', b'c'][:]),
  )
  inspect(Repr(mutable), content="<BytesMut: [0x61, 0x62, 0x63, 0x62, 0x63]>")
  assert_eq(
    capture_buffer_result(() => mutable.extend_from_within(-1, 2)) is Err(_),
    true,
  )
}

///|
test "BytesMut management and split_off preserve contents" {
  assert_eq(
    capture_buffer_result(() => @buffer.BytesMut::new(capacity=-1))
    is Err(InvalidRange(_)),
    true,
  )
  let mutable = @buffer.BytesMut::new(capacity=8, max_capacity=16)
  assert_true(mutable.capacity() >= 8)
  assert_eq(mutable.is_empty(), true)
  mutable.put_slice([b'a', b'b', b'c', b'd'][:])
  mutable.truncate(2)
  mutable.put_byte(b'Z')
  assert_eq(mutable.view(), [b'a', b'b', b'Z'])
  let suffix = mutable.split_off(1)
  assert_eq(mutable.view(), [b'a'])
  assert_eq(suffix.view(), [b'b', b'Z'])
  suffix.with_writable(view => view[0] = b'B')
  assert_eq(suffix.view(), [b'B', b'Z'])
  mutable.clear()
  mutable.put_bytes(suffix.freeze())
  assert_eq(mutable.view(), [b'B', b'Z'])
  assert_eq(
    capture_buffer_result(() => mutable.truncate(3)) is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => mutable.split_to(3)) is Err(Underflow(_, _)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => mutable.split_off(3)) is Err(InvalidRange(_)),
    true,
  )
  assert_eq(
    capture_buffer_result(() => mutable.reserve(-1))
    is Err(CapacityOverflow(_, _)),
    true,
  )
}

///|
test "typed signed float and spare-capacity APIs preserve ranges" {
  let mutable = @buffer.BytesMut::new(capacity=2)
  mutable.put_i8(-1)
  mutable.put_i16_be(Int16::from_int(-1234))
  mutable.put_i32_le(-123456)
  mutable.put_i64_be(-987654321L)
  mutable.put_f32_le(1.5)
  mutable.put_f64_be(-2.25)
  let cursor = mutable.freeze().cursor()
  assert_eq(cursor.get_i8(), -1)
  assert_eq(cursor.get_i16_be(), Int16::from_int(-1234))
  assert_eq(cursor.get_i32_le(), -123456)
  assert_eq(cursor.get_i64_be(), -987654321L)
  assert_eq(cursor.get_f32_le(), 1.5)
  assert_eq(cursor.get_f64_be(), -2.25)

  let spare = @buffer.BytesMut::new(capacity=4)
  let committed = spare.with_spare_capacity(2, view => {
    view[0] = b'x'
    view[1] = b'y'
    (2, 7)
  })
  assert_eq(committed, 7)
  assert_eq(spare.freeze().view(), [b'x', b'y'])
  spare.resize(4, value=b'z')
  assert_eq(spare.view(), [b'x', b'y', b'z', b'z'])
}

///|
test "split unsplit reclaim and zero-copy bytes view" {
  let mutable = @buffer.BytesMut::from_array([b'a', b'b', b'c', b'd'][:])
  let prefix = mutable.split_to(2)
  assert_true(prefix.try_unsplit(mutable))
  assert_eq(prefix.view(), [b'a', b'b', b'c', b'd'])
  assert_eq(prefix.freeze().as_bytes_view().to_owned(), [b'a', b'b', b'c', b'd'])
  let reclaim = @buffer.BytesMut::new(capacity=8)
  reclaim.put_slice([b'a', b'b', b'c'][:])
  ignore(reclaim.split_to(2))
  assert_true(reclaim.try_reclaim(3))
  let shared = @buffer.BytesMut::new(capacity=4)
  shared.put_slice([b'a', b'b', b'c'][:])
  ignore(shared.freeze())
  assert_false(shared.try_reclaim(2))
}

///|
test "COW detach preserves spare capacity without exponential growth" {
  let mutable = @buffer.BytesMut::new(capacity=8)
  mutable.put_byte(b'a')
  let first = mutable.freeze()
  for byte in [b'b', b'c', b'd'] {
    mutable.put_byte(byte)
    ignore(mutable.freeze())
    assert_eq(mutable.capacity(), 8)
  }
  assert_eq(first.view(), [b'a'])
  assert_eq(mutable.view(), [b'a', b'b', b'c', b'd'])
}

///|
test "buffer invalid branches and remaining typed directions" {
  let mutable = @buffer.BytesMut::new(capacity=8)
  assert_eq(capture_buffer_result(() => mutable.put_i8(128)) is Err(_), true)
  assert_eq(capture_buffer_result(() => mutable.resize(-1)) is Err(_), true)
  mutable.put_i16_le(Int16::from_int(-7))
  mutable.put_i32_be(-8)
  mutable.put_i64_le(-9L)
  mutable.put_f32_be(3.5)
  mutable.put_f64_le(4.5)
  let cursor = mutable.freeze().cursor()
  assert_eq(cursor.get_i16_le(), Int16::from_int(-7))
  assert_eq(cursor.get_i32_be(), -8)
  assert_eq(cursor.get_i64_le(), -9L)
  assert_eq(cursor.get_f32_be(), 3.5)
  assert_eq(cursor.get_f64_le(), 4.5)

  let left = @buffer.BytesMut::from_array([b'a', b'b'][:])
  let right = @buffer.BytesMut::from_array([b'c'][:])
  assert_eq(left.try_unsplit(right), false)
  left.unsplit(right)
  assert_eq(left.view(), [b'a', b'b', b'c'])
  let shared = @buffer.BytesMut::from_array([b'x', b'y', b'z'][:])
  ignore(shared.split_to(2))
  assert_eq(capture_buffer_result(() => shared.try_reclaim(-1)) is Err(_), true)
  let invalid_spare = capture_buffer_result(() => {
    ignore(shared.with_spare_capacity(1, _ => (-1, ())))
  })
  assert_eq(invalid_spare is Err(_), true)
}

///|
test "Buf and BufMut trait dispatch covers the public forwarding surface" {
  let mutable = @buffer.BytesMut::new(capacity=32)
  assert_true(@buffer.BufMut::remaining_mut(mutable) > 0)
  @buffer.BufMut::reserve(mutable, 8)
  @buffer.BufMut::put_byte(mutable, b'X')
  @buffer.BufMut::put_slice(mutable, [b'\x01', b'\x02', b'\x03', b'\x04'][:])
  let extra = @buffer.SharedBytes::from_array([b'Y'][:])
  @buffer.BufMut::put_bytes(mutable, extra)
  @buffer.BufMut::put_bytes_view(mutable, b"Z"[:])
  let bytes = @buffer.BufMut::freeze(mutable)
  let cursor = bytes.cursor()
  assert_eq(@buffer.Buf::remaining(cursor), 7)
  assert_eq(@buffer.Buf::chunk(cursor).len(), 7)
  assert_eq(@buffer.Buf::get_u8(cursor), b'X')
  assert_eq(@buffer.Buf::get_u32_be(cursor), 0x01020304U)
  let target = Array::make(2, (0).to_byte())
  assert_eq(@buffer.Buf::copy_to(cursor, target.mut_view()), 2)
  assert_eq(target, [b'Y', b'Z'])
  assert_eq(bytes.to_bytes(), b"X\x01\x02\x03\x04YZ")

  let typed = @buffer.BytesMut::new()
  typed.put_u16_be(0x1234U.to_uint16())
  typed.put_u16_le(0x5678U.to_uint16())
  typed.put_u32_le(0x89ABCDEFU)
  typed.put_u64_be(0x0123456789ABCDEFUL)
  typed.put_u64_le(0xFEDCBA9876543210UL)
  let cursor = typed.freeze().cursor()
  assert_eq(@buffer.Buf::get_u16_be(cursor), 0x1234U.to_uint16())
  assert_eq(@buffer.Buf::get_u16_le(cursor), 0x5678U.to_uint16())
  assert_eq(@buffer.Buf::get_u32_le(cursor), 0x89ABCDEFU)
  assert_eq(@buffer.Buf::get_u64_be(cursor), 0x0123456789ABCDEFUL)
  assert_eq(@buffer.Buf::get_u64_le(cursor), 0xFEDCBA9876543210UL)
  @buffer.Buf::advance(cursor, 0)
}

///|
struct DefaultBufMutProbe {
  inner : @buffer.BytesMut
}

///|
impl BufMut for DefaultBufMutProbe with fn remaining_mut(self) {
  self.inner.remaining_mut()
}

///|
impl BufMut for DefaultBufMutProbe with fn reserve(self, count) {
  self.inner.reserve(count)
}

///|
impl BufMut for DefaultBufMutProbe with fn put_byte(self, byte) {
  self.inner.put_byte(byte)
}

///|
impl BufMut for DefaultBufMutProbe with fn put_slice(self, source) {
  self.inner.put_slice(source)
}

///|
impl BufMut for DefaultBufMutProbe with fn put_bytes(self, source) {
  self.inner.put_bytes(source)
}

///|
impl BufMut for DefaultBufMutProbe with fn freeze(self) {
  self.inner.freeze()
}

///|
test "BufMut BytesView default avoids an intermediate array contract" {
  let probe : DefaultBufMutProbe = { inner: @buffer.BytesMut::new(), }
  @buffer.BufMut::put_bytes_view(probe, b"view"[:])
  assert_eq(@buffer.BufMut::freeze(probe).to_bytes(), b"view")
}

///|
test "Buf defaults cross chain boundaries and take enforces its limit" {
  let left = @buffer.SharedBytes::from_array([b'\x01', b'\x02', b'\x03'][:]).cursor()
  let right = @buffer.SharedBytes::from_array([b'\x04', b'\xFF'][:]).cursor()
  let chain = @buffer.BufChain::new(left, right)
  assert_eq(@buffer.Buf::get_u32_be(chain), 0x01020304U)
  assert_eq(@buffer.Buf::get_i8(chain), -1)
  assert_eq(@buffer.Buf::remaining(chain), 0)

  let output = @buffer.BytesMut::new()
  @buffer.BufMut::put_i16_le(output, Int16::from_int(-2))
  @buffer.BufMut::put_f32_be(output, 1.5)
  let cursor = @buffer.BufTake::new(@buffer.BufMut::freeze(output).cursor(), 2)
  assert_eq(@buffer.Buf::get_i16_le(cursor), Int16::from_int(-2))
  assert_eq(@buffer.Buf::remaining(cursor), 0)
  assert_eq(
    capture_buffer_result(() => @buffer.Buf::get_u8(cursor)) is Err(_),
    true,
  )

  let short = @buffer.BufChain::new(
    @buffer.SharedBytes::from_array([b'\x01'][:]).cursor(),
    @buffer.SharedBytes::new().cursor(),
  )
  assert_eq(
    capture_buffer_result(() => @buffer.Buf::get_u16_be(short)) is Err(_),
    true,
  )
  assert_eq(@buffer.Buf::remaining(short), 1)

  let bounded = @buffer.BytesMut::new(max_capacity=1)
  assert_eq(
    capture_buffer_result(() => {
      @buffer.BufMut::put_u16_be(bounded, 1U.to_uint16())
    })
    is Err(_),
    true,
  )
  assert_eq(bounded.len(), 0)
}

///|
fn default_cursor(
  bytes : ArrayView[Byte],
) -> @buffer.BufChain[@buffer.BytesCursor, @buffer.BytesCursor] {
  @buffer.BufChain::new(
    @buffer.SharedBytes::new().cursor(),
    @buffer.SharedBytes::from_array(bytes).cursor(),
  )
}

///|
test "Buf and BufMut typed defaults cover every portable scalar direction" {
  let encoded = @buffer.BytesMut::new()
  @buffer.BufMut::put_byte(encoded, b'\xFE')
  @buffer.BufMut::put_i8(encoded, -2)
  @buffer.BufMut::put_u16_be(encoded, 0x1234U.to_uint16())
  @buffer.BufMut::put_u16_le(encoded, 0x1234U.to_uint16())
  @buffer.BufMut::put_i16_be(encoded, Int16::from_int(-1234))
  @buffer.BufMut::put_i16_le(encoded, Int16::from_int(-1234))
  @buffer.BufMut::put_u32_be(encoded, 0x89ABCDEFU)
  @buffer.BufMut::put_u32_le(encoded, 0x89ABCDEFU)
  @buffer.BufMut::put_i32_be(encoded, -123456)
  @buffer.BufMut::put_i32_le(encoded, -123456)
  @buffer.BufMut::put_f32_be(encoded, 1.5)
  @buffer.BufMut::put_f32_le(encoded, 1.5)
  @buffer.BufMut::put_u64_be(encoded, 0x0123456789ABCDEFUL)
  @buffer.BufMut::put_u64_le(encoded, 0x0123456789ABCDEFUL)
  @buffer.BufMut::put_i64_be(encoded, -987654321L)
  @buffer.BufMut::put_i64_le(encoded, -987654321L)
  @buffer.BufMut::put_f64_be(encoded, -2.25)
  @buffer.BufMut::put_f64_le(encoded, -2.25)
  assert_true(@buffer.BufMut::has_remaining_mut(encoded))
  let bytes = encoded.view()
  let cursor = default_cursor(bytes)
  assert_eq(@buffer.Buf::get_u8(cursor), b'\xFE')
  assert_eq(@buffer.Buf::get_i8(cursor), -2)
  assert_eq(@buffer.Buf::get_u16_be(cursor), 0x1234U.to_uint16())
  assert_eq(@buffer.Buf::get_u16_le(cursor), 0x1234U.to_uint16())
  assert_eq(@buffer.Buf::get_i16_be(cursor), Int16::from_int(-1234))
  assert_eq(@buffer.Buf::get_i16_le(cursor), Int16::from_int(-1234))
  assert_eq(@buffer.Buf::get_u32_be(cursor), 0x89ABCDEFU)
  assert_eq(@buffer.Buf::get_u32_le(cursor), 0x89ABCDEFU)
  assert_eq(@buffer.Buf::get_i32_be(cursor), -123456)
  assert_eq(@buffer.Buf::get_i32_le(cursor), -123456)
  assert_eq(@buffer.Buf::get_f32_be(cursor), 1.5)
  assert_eq(@buffer.Buf::get_f32_le(cursor), 1.5)
  assert_eq(@buffer.Buf::get_u64_be(cursor), 0x0123456789ABCDEFUL)
  assert_eq(@buffer.Buf::get_u64_le(cursor), 0x0123456789ABCDEFUL)
  assert_eq(@buffer.Buf::get_i64_be(cursor), -987654321L)
  assert_eq(@buffer.Buf::get_i64_le(cursor), -987654321L)
  assert_eq(@buffer.Buf::get_f64_be(cursor), -2.25)
  assert_eq(@buffer.Buf::get_f64_le(cursor), -2.25)
  assert_eq(@buffer.Buf::remaining(cursor), 0)
}

///|
test "BufChain and BufTake copy chunk and invalid paths preserve bounds" {
  let chain = @buffer.BufChain::new(
    @buffer.SharedBytes::from_array([b'a'][:]).cursor(),
    @buffer.SharedBytes::from_array([b'b', b'c'][:]).cursor(),
  )
  assert_eq(@buffer.Buf::chunk(chain).to_bytes(), b"a")
  let destination = Array::make(3, b'-')
  assert_eq(@buffer.Buf::copy_to(chain, destination.mut_view()), 3)
  assert_eq(destination, [b'a', b'b', b'c'])
  let (first, second) = chain.into_parts()
  assert_true(first.is_empty())
  assert_true(second.is_empty())

  let source = @buffer.SharedBytes::from_array([b'x', b'y', b'z'][:])
  let take = @buffer.BufTake::new(source.cursor(), 2)
  assert_eq(@buffer.Buf::chunk(take).to_bytes(), b"xy")
  let copied = Array::make(4, b'-')
  assert_eq(@buffer.Buf::copy_to(take, copied.mut_view()), 2)
  assert_eq(copied, [b'x', b'y', b'-', b'-'])
  assert_eq(take.limit(), 0)
  assert_true(take.into_inner().remaining() == 1)
  assert_eq(
    capture_buffer_result(() => @buffer.BufTake::new(source.cursor(), -1))
    is Err(_),
    true,
  )
  let first_only = @buffer.BufChain::new(
    @buffer.SharedBytes::from_array([b'a', b'b'][:]).cursor(),
    @buffer.SharedBytes::from_array([b'c'][:]).cursor(),
  )
  let one = Array::make(1, b'-')
  assert_eq(@buffer.Buf::copy_to(first_only, one.mut_view()), 1)
  assert_eq(one, [b'a'])
  assert_eq(
    capture_buffer_result(() => @buffer.Buf::advance(first_only, 9)) is Err(_),
    true,
  )
  let invalid_take = @buffer.BufTake::new(
    @buffer.SharedBytes::from_array([b'x'][:]).cursor(),
    1,
  )
  assert_eq(
    capture_buffer_result(() => @buffer.Buf::advance(invalid_take, 2)) is Err(_),
    true,
  )
}

///|
test "visible value errors equality ordering and hashing cover both outcomes" {
  let backing = FixedArray::make(1, b'x')
  assert_eq(
    capture_buffer_result(() => {
      @buffer.SharedBytes::unsafe_adopt_fixed_array(backing, -1, 1)
    })
    is Err(_),
    true,
  )
  let value = @buffer.SharedBytes::from_array([b'a', b'b'][:])
  assert_eq(capture_buffer_result(() => value.prefix(3)) is Err(_), true)
  assert_eq(capture_buffer_result(() => value.split_at(-1)) is Err(_), true)
  assert_eq(
    @buffer.SharedBytes::from_array([b'\x7F'][:]).cursor().get_i8(),
    127,
  )
  assert_eq(value == @buffer.SharedBytes::from_array([b'a'][:]), false)
  assert_eq(value == @buffer.SharedBytes::from_array([b'a', b'c'][:]), false)
  assert_true(value < @buffer.SharedBytes::from_array([b'a', b'b', b'c'][:]))
  assert_eq(
    Hash::hash(value),
    Hash::hash(@buffer.SharedBytes::from_array([b'a', b'b'][:])),
  )

  let shorter = @buffer.BytesMut::from_array([b'a'][:])
  let different = @buffer.BytesMut::from_array([b'a', b'c'][:])
  assert_eq(shorter == different, false)
  assert_eq(different == @buffer.BytesMut::from_array([b'a', b'b'][:]), false)
  different.resize(1)
  assert_eq(different.view(), [b'a'])
  let all = different.split()
  assert_true(different.is_empty())
  assert_eq(all.view(), [b'a'])
}

///|
test "typed default underflow and invalid i8 remain atomic" {
  let one = [b'\x01'][:]
  assert_eq(@buffer.Buf::get_i8(default_cursor(one)), 1)
  let checks : Array[() -> Unit raise @buffer.BufferError] = [
    () => ignore(@buffer.Buf::get_u16_le(default_cursor(one))),
    () => ignore(@buffer.Buf::get_u32_be(default_cursor(one))),
    () => ignore(@buffer.Buf::get_u32_le(default_cursor(one))),
    () => ignore(@buffer.Buf::get_u64_be(default_cursor(one))),
    () => ignore(@buffer.Buf::get_u64_le(default_cursor(one))),
  ]
  for check in checks {
    assert_eq(capture_buffer_result(check) is Err(_), true)
  }
  let output = @buffer.BytesMut::new(max_capacity=4)
  assert_eq(
    capture_buffer_result(() => @buffer.BufMut::put_i8(output, 128)) is Err(_),
    true,
  )
  assert_true(output.is_empty())
}

///|
test "writable callbacks cannot change frozen bytes through retained views" {
  let data = @buffer.BytesMut::from_array([b'a'][:])
  let (view, during) = data.with_writable(view => {
    let snapshot = data.freeze()
    view[0] = b'b'
    (view, snapshot)
  })
  let after = data.freeze()
  view[0] = b'c'
  assert_eq(during.to_bytes(), b"a")
  assert_eq(after.to_bytes(), b"b")
  let spare = data.with_spare_capacity(1, view => {
    view[0] = b'd'
    (1, view)
  })
  let committed = data.freeze()
  spare[0] = b'e'
  assert_eq(committed.to_bytes(), b"bd")
}

///|
test "Core Bytes ranges stay immutable when adopted then extended" {
  let core = b"_abcdef_"
  let source = @buffer.SharedBytes::from_bytes(core[1:7])
  assert_eq(source.to_bytes(), b"abcdef")
  let mutable = @buffer.BytesMut::new()
  mutable.put_bytes(source.prefix(2))
  mutable.put_bytes(source.suffix(2))
  let snapshot = mutable.freeze()
  assert_true(
    physical_equal(
      snapshot.as_bytes_view().data(),
      source.as_bytes_view().data(),
    ),
  )
  mutable.with_writable(view => view[1] = b'!')
  assert_eq(mutable.freeze().to_bytes(), b"a!cdef")
  assert_eq(snapshot.to_bytes(), b"abcdef")
  assert_eq(core, b"_abcdef_")
  let limited = @buffer.BytesMut::new(max_capacity=2)
  limited.put_bytes(source.prefix(2))
  assert_eq(limited.remaining_mut(), 0)
  assert_eq(limited.freeze().to_bytes(), b"ab")
}
