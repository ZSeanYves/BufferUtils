///|
/// Encode a length-prefixed UTF-8 frame, split it across disjoint transport
/// buffers and feed the payload through the public synchronous adapters.
test "portable framed transfer" {
  let out = @buffer.BytesMut::new(max_capacity=64)
  out.put_u16_be(6U.to_uint16())
  out.put_utf8("月亮")
  let frame = out.freeze()
  out.clear()
  out.put_utf8("next")
  for cut in 0..<=frame.len() {
    let wire = @buffer.SegmentedBuf::new()
    let view = frame.as_bytes_view()
    wire.push(@buffer.SharedBytes::copy_from_bytes(view[:cut]))
    wire.push(@buffer.SharedBytes::copy_from_bytes(view[cut:]))
    let length = @buffer.Buf::get_u16_be(wire).to_int()
    let source = @io.BufReaderAdapter::new(wire)
    let payload = @io.Take::new(source, length.to_int64())
    let sink = @io.MemoryWriter::new(max_chunk=1)
    assert_eq(@io.copy(payload, sink, buffer_size=3), 6L)
    assert_eq(sink.to_shared_bytes().cursor().get_utf8(length), "月亮")
    assert_false(wire.has_remaining())
  }
  assert_eq(out.freeze().to_bytes(), b"next")
}
