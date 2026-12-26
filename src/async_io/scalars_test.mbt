///|
async fn[W : @async_io.AsyncWrite] send_fields(w : W) -> Unit {
  w.write_u8(b'!')
  w.write_i8(-128)
  w.write_i16_be(-2)
  w.write_i16_le(-2)
  w.write_u16_be(0x89ab)
  w.write_u16_le(0x89ab)
  w.write_i32_be(-2147483648)
  w.write_i32_le(-2147483648)
  w.write_u32_be(0xdeadbeef)
  w.write_u32_le(0xdeadbeef)
  w.write_i64_be(-9223372036854775808L)
  w.write_i64_le(-9223372036854775808L)
  w.write_u64_be(0x1122334455667788UL)
  w.write_u64_le(0x1122334455667788UL)
  w.write_f32_be(-0.5)
  w.write_f32_le(-0.5)
  w.write_f64_be(1.0)
  w.write_f64_le(1.0)
  w.shutdown()
}

///|
async fn[R : @async_io.AsyncRead] receive_fields(r : R) -> Unit {
  assert_eq(r.read_u8(), b'!')
  assert_eq(r.read_i8(), -128)
  assert_eq(r.read_i16_be(), -2)
  assert_eq(r.read_i16_le(), -2)
  assert_eq(r.read_u16_be(), 0x89ab)
  assert_eq(r.read_u16_le(), 0x89ab)
  assert_eq(r.read_i32_be(), -2147483648)
  assert_eq(r.read_i32_le(), -2147483648)
  assert_eq(r.read_u32_be(), 0xdeadbeef)
  assert_eq(r.read_u32_le(), 0xdeadbeef)
  assert_eq(r.read_i64_be(), -9223372036854775808L)
  assert_eq(r.read_i64_le(), -9223372036854775808L)
  assert_eq(r.read_u64_be(), 0x1122334455667788UL)
  assert_eq(r.read_u64_le(), 0x1122334455667788UL)
  assert_eq(r.read_f32_be(), -0.5)
  assert_eq(r.read_f32_le(), -0.5)
  assert_eq(r.read_f64_be(), 1.0)
  assert_eq(r.read_f64_le(), 1.0)
  assert_eq(r.read_to_end(), b"")
}

///|
async test "integer and IEEE fields cross one-byte flow control boundaries" {
  let (out, input) = @async_io.duplex(capacity=1)
  assert_eq(
    failure(() => @async_io.AsyncWrite::write_i8(out, -129)).kind,
    InvalidInput,
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(g => {
      let task = g.spawn(() => send_fields(out))
      receive_fields(input)
      task.wait()
    })
  })
  let wire = @async_io.AsyncMemoryWriter::new()
  send_fields(wire)
  assert_eq(
    wire.to_bytes(),
    b"!\x80\xff\xfe\xfe\xff\x89\xab\xab\x89" +
    b"\x80\x00\x00\x00\x00\x00\x00\x80\xde\xad\xbe\xef\xef\xbe\xad\xde" +
    b"\x80\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x80" +
    b"\x11\x22\x33\x44\x55\x66\x77\x88\x88\x77\x66\x55\x44\x33\x22\x11" +
    b"\xbf\x00\x00\x00\x00\x00\x00\xbf\x3f\xf0\x00\x00\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00\x00\x00\xf0\x3f",
  )
}
