///|
fn[T] rejected(
  f : () -> T raise @buffer.BufferError,
) -> @buffer.BufferError raise {
  try f() catch {
    e => e
  } noraise {
    _ => fail("expected a buffer error")
  }
}

///|
test "retained ranges compose without copying and compare by content" {
  let backing = b"---framed---"
  let body = @buffer.SharedBytes::from_bytes(backing[2:10]).slice(1, 7)
  let cut = body.clone().split_at(4)
  let (a, b) = cut.into_parts()
  guard a.try_join(b) is Some(joined) else { fail("lost adjacency") }
  assert_true(physical_equal(joined.as_bytes_view().data(), backing))
  assert_eq(joined.as_bytes_view().start_offset(), 3)
  assert_eq(joined, body)
  assert_true(b.try_join(a) is None)
  assert_eq(@buffer.SharedBytes::new().try_join(body), Some(body))
  assert_eq(body.try_join(@buffer.SharedBytes::new()), Some(body))
  let copy = @buffer.SharedBytes::from_array(body.to_array())
  assert_eq(copy, joined)
  assert_eq(Hash::hash(copy), Hash::hash(joined))
  assert_eq(Compare::compare(a, body), -1)
  assert_eq(Compare::compare(copy, body), 0)
  assert_eq(Compare::compare(body, a), 1)
  assert_true(rejected(() => body.prefix(7)) is InvalidRange(_))
  assert_true(rejected(() => body.suffix(-1)) is InvalidRange(_))
  assert_true(rejected(() => body.slice(3, 2)) is InvalidRange(_))
  assert_true(rejected(() => body.split_at(0x7fffffff)) is InvalidRange(_))
  let tmp = b"__framed".to_fixedarray()
  let safe = @buffer.SharedBytes::from_fixed_array(tmp, 2, 8)
  tmp[2] = b'F'
  assert_eq(safe, body)
  assert_true(
    rejected(() => @buffer.SharedBytes::from_fixed_array(tmp, 8, 9))
    is InvalidRange(_),
  )
  let owned = @buffer.SharedBytes::unsafe_adopt_fixed_array(tmp, 2, 8)
  assert_eq(owned.to_bytes(), b"Framed")
}

///|
test "mutable siblings and escaped callback views cannot edit a snapshot" {
  let draft = @buffer.BytesMut::new(capacity=16, max_capacity=20)
  draft.put_bytes_view(b"base")
  let first = draft.freeze()
  assert_false(draft.try_reclaim(1))
  let held = draft.with_writable(view => {
    view[0] = b'v'
    view
  })
  let second = draft.freeze()
  let spare = draft.with_spare_capacity(2, view => {
    view[0] = b'!'
    (1, view)
  })
  let third = draft.freeze()
  held[0] = b'?'
  spare[0] = b'?'
  let tail = draft.split_off(2)
  assert_true(draft.try_unsplit(tail))
  tail.clear()
  tail.put_utf8("independent")
  assert_eq(first.to_bytes(), b"base")
  assert_eq(second.to_bytes(), b"vase")
  assert_eq(third.to_bytes(), b"vase!")
  assert_eq(draft.freeze(), third)
  assert_true(
    rejected(() => draft.with_spare_capacity(3, v => (v.length() + 1, ())))
    is InvalidRange(_),
  )
  assert_eq(draft.freeze(), third)
  let edited = first.to_mut()
  edited.resize(6, value=b'.')
  assert_eq(edited.view(), [b'b', b'a', b's', b'e', b'.', b'.'])
  assert_eq(first.to_bytes(), b"base")
}

///|
test "reclaim compacts consumed storage and overlapping appends are stable" {
  let buf = @buffer.BytesMut::new(capacity=6)
  buf.put_bytes_view(b"abcdef")
  buf.advance(3)
  assert_false(buf.try_reclaim(4))
  assert_true(buf.try_reclaim(3))
  buf.put_slice(buf.view())
  assert_eq(buf.freeze().to_bytes(), b"defdef")
  buf.extend_from_within(2, 5)
  assert_eq(buf.freeze().to_bytes(), b"defdeffde")
  let head = buf.split_to(3)
  head.put_byte(b'!')
  assert_false(head.try_unsplit(buf))
  head.unsplit(buf)
  assert_eq(head.freeze().to_bytes(), b"def!deffde")
  let out = FixedArray::make(9, b' ')
  assert_eq(head.copy_to(out.mut_view(start=3)), 6)
  assert_eq(out[:], b"   def!de".to_array()[:])
  assert_eq(head.copy_to_bytes(4).to_bytes(), b"ffde")
  assert_true(head.is_empty())
}

///|
test "integer overflow and invalid edits never commit a prefix" {
  let buf = @buffer.BytesMut::zeroed(2, max_capacity=4)
  buf.put_byte(7)
  let checkpoint = buf.freeze()
  assert_true(rejected(() => buf.put_u32_be(42U)) is CapacityOverflow(3, 4))
  assert_true(
    rejected(() => buf.reserve(0x7fffffff)) is CapacityOverflow(3, 0x7fffffff),
  )
  assert_true(rejected(() => buf.try_reclaim(-1)) is CapacityOverflow(_, _))
  assert_true(rejected(() => buf.put_i8(-129)) is InvalidRange(_))
  assert_true(rejected(() => buf.split_to(-2)) is Underflow(_, _))
  assert_true(rejected(() => buf.split_off(4)) is InvalidRange(_))
  assert_true(rejected(() => buf.extend_from_within(1, 4)) is InvalidRange(_))
  assert_true(rejected(() => buf.truncate(-1)) is InvalidRange(_))
  assert_true(
    rejected(() => @buffer.BytesMut::new(capacity=1, max_capacity=0))
    is InvalidRange(_),
  )
  assert_true(
    rejected(() => @buffer.BytesMut::from_array([b'x'], max_capacity=0))
    is InvalidRange(_),
  )
  assert_eq(buf.freeze(), checkpoint)
  assert_true(buf.has_remaining_mut())
  buf.put_u8(0)
  assert_false(buf.has_remaining_mut())
  assert_true(buf.try_reclaim(0))
}

///|
test "mixed mutations agree with a value model while old snapshots stay live" {
  for seed in [1U, 0x81234567U, 0x987abcdeU] {
    let buf = @buffer.BytesMut::new(max_capacity=128)
    let mut model : Array[Byte] = []
    let saved : Array[(@buffer.SharedBytes, Bytes)] = []
    let mut rng = seed
    for step in 0..<12000 {
      rng = rng * 1664525U + 1013904223U
      let n = model.length()
      let at = (rng >> 12).reinterpret_as_int() % (n + 1)
      let c = (rng >> 24).to_byte()
      match (rng >> 16) % 9 {
        0 if n < 128 => {
          buf.put_byte(c)
          model.push(c)
        }
        1 => {
          buf.truncate(at)
          model.truncate(at)
        }
        2 => {
          let len = c.to_int() % 129
          buf.resize(len, value=c)
          model.resize(len, c)
        }
        3 => {
          let prefix = buf.split_to(at)
          assert_eq(prefix.view(), model[:at])
          model = model[at:].to_owned()
        }
        4 => {
          let suffix = buf.split_off(at)
          assert_eq(suffix.view(), model[at:])
          buf.unsplit(suffix)
        }
        5 if n + at <= 128 => {
          buf.extend_from_within(0, at)
          let block = model[:at].to_owned()
          model.append(block)
        }
        6 if at < n => {
          buf.with_writable(v => v[at] = c)
          model[at] = c
        }
        7 => {
          let all = buf.split()
          buf.put_bytes(all.freeze())
        }
        _ => saved.push((buf.freeze(), Bytes::from_array(model)))
      }
      if buf.view() != model[:] || buf.len() + buf.remaining_mut() != 128 {
        fail("seed=\{seed}, step=\{step}")
      }
    }
    for pair in saved {
      assert_eq(pair.0.to_bytes(), pair.1)
    }
  }
}

///|
test "a borrowed subrange detaches without reserving its entire parent" {
  let bytes = Bytes::makei(65536, i => i.to_byte())
  let sub = @buffer.SharedBytes::from_bytes(bytes[60000:60003])
  let m = sub.to_mut()
  assert_eq(m.capacity(), 3)
  m.put_bytes(@buffer.SharedBytes::from_bytes(bytes[60003:60005]))
  assert_eq(m.capacity(), 5)
  assert_true(physical_equal(m.freeze().as_bytes_view().data(), bytes))
  m.put_byte(b'!')
  assert_true(m.capacity() < 32)
  assert_eq(m.freeze().to_bytes(), bytes[60000:60005].to_owned() + b"!")
  assert_eq(sub.to_bytes(), bytes[60000:60003].to_owned())
  let reserved = @buffer.BytesMut::new(capacity=24, max_capacity=24)
  reserved.put_slice([1, 2, 3])
  let snapshot = reserved.freeze()
  reserved.advance(1)
  reserved.put_byte(4)
  assert_eq(reserved.capacity(), 23)
  assert_eq(snapshot.view(), [1, 2, 3])
  assert_eq(reserved.view(), [2, 3, 4])
  assert_false(reserved.try_unsplit(m))
}

///|
test "zero-width splits do not forfeit unique writable capacity" {
  let b = @buffer.BytesMut::new(capacity=4)
  b.put_byte(1)
  assert_true(b.split_to(0).is_empty())
  assert_true(b.split_off(b.len()).is_empty())
  assert_true(b.try_reclaim(3))
  let head = b.split_to(1)
  b.unsplit(head)
  assert_eq(b.freeze().view(), [1])
}

///|
test "compaction makes room without overwriting an aliased append" {
  let b = @buffer.BytesMut::new(capacity=16)
  b.put_bytes_view(b"123456789abcdef")
  b.advance(8)
  b.put_slice(b.view()[1:])
  assert_eq(b.capacity(), 16)
  assert_eq(b.freeze().to_bytes(), b"9abcdefabcdef")
  let b = @buffer.BytesMut::new(capacity=64)
  for i in 0..<256 {
    b.put_u64_le(i.to_uint64())
    b.advance(8)
  }
  b.reserve(16)
  assert_eq(b.capacity(), 64)
  assert_true(b.try_reclaim(64))
}
