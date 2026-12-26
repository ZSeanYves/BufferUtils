///|
/// One warm-up and seven timed runs. Keep output checks outside the timer.
async fn measure(name : String, batch : Int32, run : async () -> Int32) -> Unit {
  let expected = run()
  let times = []
  for _ in 0..<7 {
    let start = @timer.monotonic_clock_start()
    let mut check = 0
    for _ in 0..<batch {
      check += run()
    }
    let elapsed = @timer.monotonic_clock_end(start)
    guard! check == expected * batch
    times.push(elapsed * 1000.0 / batch.to_double())
  }
  times.sort()
  println("\{name} \{expected} \{times[3].to_int()} ns")
}

///|
fn main {
  let data = Bytes::makei(4194304, i => (i * 17 + 13).to_byte())
  let shared = @buffer.SharedBytes::from_bytes(data)
  measure("slice", 4, () => {
    let mut sum = 0
    for i in 0..<1000000 {
      let pos = (i * 37) & 65535
      let part = shared.slice(pos, pos + 64)
      sum += part.as_bytes_view()[63].to_int()
    }
    sum
  })
  measure("u32", 16, () => {
    let buf = @buffer.BytesMut::new(capacity=1048576)
    for i in 0..<262144 {
      buf.put_u32_le((i * 37).reinterpret_as_uint())
    }
    let r = buf.freeze().cursor()
    let mut sum = 0U
    while !r.is_empty() {
      sum += r.get_u32_le()
    }
    sum.reinterpret_as_int()
  })
  let reader = @io.Cursor::new(data.to_array())
  measure("read-to-end", 32, () => {
    @io.Seek::rewind(reader)
    let result = @io.read_to_shared_bytes(reader)
    result.len() + result.view()[31].to_int()
  })
  let packet = data[:63].to_owned()
  measure("buffered-write", 16, () => {
    let writer = @io.MemoryWriter::new()
    let buffered = @io.BufWriter::new(writer)
    for _ in 0..<65536 {
      @io.write_all_bytes(buffered, packet)
    }
    @io.Write::flush(buffered)
    let result = writer.to_shared_bytes()
    result.len() + result.view()[31].to_int()
  })
  measure("async-copy", 128, () => {
    let input = @async_io.AsyncMemoryReader::new(data[:])
    let out = @async_io.AsyncMemoryWriter::new()
    let n = @async_io.copy(input, out)
    n.to_int() + out.to_shared_bytes().view()[31].to_int()
  })
  // A buffered source exercises the scratch path, which materializes
  // the entire output even when the original input is immutable.
  measure("async-buffered-copy", 16, () => {
    let reader = @async_io.AsyncMemoryReader::new(data[:])
    let input = @async_io.AsyncBufReader::new(reader, capacity=8192)
    let out = @async_io.AsyncMemoryWriter::new()
    let n = @async_io.copy(input, out)
    let result = out.to_shared_bytes()
    guard! !physical_equal(result.as_bytes_view().data(), data)
    n.to_int() + result.view()[31].to_int()
  })
  @async.with_timeout(30000, () => {
    measure("duplex", 32, () => {
      let (out, input) = @async_io.duplex(capacity=4096)
      let dst = FixedArray::make(4096, b'\x00')
      let mut sum = 0
      for i in 0..<1024 {
        @async_io.AsyncWrite::write_all(out, data, offset=i * 4096, len=4096)
        @async_io.AsyncRead::read_exact(input, dst)
        sum += dst[i].to_int()
      }
      sum
    })
  })
}
