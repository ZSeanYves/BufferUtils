# BufferUtils

[简体中文](https://github.com/moonbit-community/BufferUtils/blob/main/README_zh_CN.md) · [API](https://mooncakes.io/docs/ZSeanYves/bufferutils) · [CI](https://github.com/moonbit-community/BufferUtils/actions/workflows/ci.yml)

Encode binary frames, parse fragmented input and move bytes between memory,
files and sockets in MoonBit. The library depends only on MoonBit Core and,
for native I/O, the host operating system.

The source now lives at [moonbit-community/BufferUtils](https://github.com/moonbit-community/BufferUtils).
Please [report issues there](https://github.com/moonbit-community/BufferUtils/issues).
The Mooncakes module name and import prefix remain `ZSeanYves/bufferutils`.

| Import under `ZSeanYves/bufferutils/` | Use it for | Targets |
| --- | --- | --- |
| `buffer` | `SharedBytes`, `BytesMut`, cursors, endian codecs, segmented input | Native, JS, Wasm, Wasm GC |
| `io` | `Read`, `Write`, `Seek`, buffering, records, stream adapters | Native, JS, Wasm, Wasm GC |
| `async_io` | Core async files and TCP, byte-bounded duplex streams, relays | Native |
| `native` | Blocking files, TCP, vectored operations, read-only file mappings | Native |

## Encode once, read in pieces

Run `moon add ZSeanYves/bufferutils@0.40.1` in your module. For a
`frame_test.mbt` file, put these imports in `moon.pkg`. Omit `for "test"`
when using the library in application code.

```moonbit
import {
  "ZSeanYves/bufferutils/buffer",
  "ZSeanYves/bufferutils/io",
} for "test"
```

This frame has a two-byte big-endian length and a UTF-8 payload. The header
arrives across two independent packets. The decoder reads the field across
the boundary without flattening the entire stream.

```mbt
test "decode a split frame" {
  let out = @buffer.BytesMut::new(max_capacity=1024)
  out.put_u16_be(6U.to_uint16())
  out.put_utf8("月亮")
  let frame = out.freeze()
  out.clear()
  out.put_utf8("next")

  let packets = @buffer.SegmentedBuf::new()
  let bytes = frame.as_bytes_view()
  packets.push(@buffer.SharedBytes::copy_from_bytes(bytes[:1]))
  packets.push(@buffer.SharedBytes::copy_from_bytes(bytes[1:]))
  let n = @buffer.Buf::get_u16_be(packets).to_int()
  let input = @io.BufReaderAdapter::new(packets)
  let payload = @io.Take::new(input, n.to_int64())
  assert_eq(@io.read_to_string(payload), "月亮")
  assert_eq(out.freeze().to_bytes(), b"next")
}
```

`Take` limits how much a consumer can read. Use `read_exact_fixed` when early
EOF must be an error. For untrusted lengths, enforce a protocol limit before
allocating. `read_to_end` and delimiter scans can grow until EOF.

## Ownership and cost

The API follows [Rust bytes](https://docs.rs/bytes/latest/bytes/).
MoonBit allows aliases, so writable storage has one owner until a snapshot or
split shares it. A later edit detaches the visible bytes. Assignment of a
mutable handle still aliases that handle.

- `SharedBytes::from_bytes`, `slice(start, end)`, `split_at` and `freeze` share
  storage. Half-open indices are relative to the current range. A small view
  can keep a large allocation alive. Its `BytesView::data()` exposes the
  parent. Use `to_bytes()` for a compact value or `copy_from_bytes` to require
  an independent copy.
- `BytesMut::view()` and `fill_buf()` are borrowed until the next mutation or
  reader operation. Use `freeze()` for a persistent value. Writable callback
  data is staged to keep escaped aliases away from future snapshots.
- `capacity()` includes reserved space. `try_reclaim(n)` only succeeds when an
  append can fit without allocating. `max_capacity` limits the logical length.
  Give up **all** mutable aliases when using `unsafe_adopt_fixed_array`.
- A failed scalar read leaves the cursor in place. `get_utf8` also leaves it
  in place on invalid text. A streaming `lines()` cursor consumes a malformed
  line and can then read the next one.

## Short transfers and recovery

As in [std::io::Read](https://doc.rust-lang.org/std/io/trait.Read.html),
a primitive transfer returns a prefix. Zero on a nonempty read means EOF.
An empty synchronous `MemoryPipe` also returns zero until data is added.
Use `duplex` for waiting and backpressure.

- `@io.copy` leaves flushing to the caller. `@async_io.copy` flushes on
  success. Both default to 8192-byte chunks and return an `Int64` count.
- Inspect `IoError::details()` for kind, operation, path, OS code and progress.
  A failed copy counts bytes accepted by the destination. The reader may
  have advanced farther. A retry of the entire input can duplicate data.
- A failed `BufWriter` drain preserves the unwritten suffix. Call `flush` to
  retry or `into_parts` to recover it. Call `finish` before dropping a writer.
  For read-ahead, `into_shared_parts` returns both the source and unread data.
  Keep a single active owner of each buffered direction.
- Custom primitives must return counts in range or fail without progress.
  Borrowed buffers cannot escape a call. Only shared writes may retain input.
  A pending poll returns `None` with no transfer. Complete transfers retry
  zero-progress `Interrupted` errors and reject a stalled write with `WriteZero`.

## Native async I/O

In a native package, add both `"ZSeanYves/bufferutils/async_io"` and
`"moonbitlang/core/async"` to the test imports. Set
`supported_targets = "native"` in `moon.pkg` and run `moon test --target native`.

```mbt
async test "reply after EOF" {
  let (client, server) = @async_io.duplex(capacity=4)
  @async_io.write_all(client, b"ping")
  @async_io.AsyncWrite::shutdown(client)
  assert_eq(@async_io.read_to_end(server), b"ping")
  @async_io.write_all(server, b"pong")
  @async_io.AsyncWrite::shutdown(server)
  assert_eq(@async_io.read_to_end(client), b"pong")
}
```

Like [Tokio duplex](https://docs.rs/tokio/latest/tokio/io/fn.duplex.html),
capacity counts unread bytes **per direction**. A partial read returns that
many bytes of credit. Writes larger than remaining capacity need a peer
reading concurrently. `copy_bidirectional` relays both directions and
half-closes the opposite writer on EOF.

`AsyncLines` and `AsyncSplit` keep partial records when `next` is cancelled.
Resume with the same cursor. `AsyncBufWriter` commits completed short writes
before waiting again. A pending cancel-safe write can be interrupted, so
`copy` may have consumed input that never reached the writer. Other writers
finish an in-flight chunk before the next read and can delay cancellation.
Only advertise `is_write_cancel_safe` if a cancelled write commits no bytes.

## Files and mappings

`@async_io.AsyncFile` serializes operations on its logical offset. Its flush
syncs the file. `copy_file` compares open file identities before truncating
the destination, including links to the same file. It writes in place.
A failed or cancelled copy can leave a partial destination.

`@native.NativeFile` uses blocking operations. Use `sync_data` or `sync_all`
for durability and `@io.Close::close` to observe close errors. Use separate
nonoverlapping destinations for vectored reads. Windows files use a
single-segment fallback. TCP supports scatter/gather on all three systems.

`@native.MappedBytes` maps a regular file of up to 2,147,483,647 bytes.
`slice(start, length)` creates an independent cursor and survives closing its
parent. `write_mapped` can return a short count and leaves the cursor alone.
**Keep the mapped file unchanged until all views close.** External truncation
can fault the process. Copy data first if the file can change.

## Development

See the [verification guide](https://github.com/moonbit-community/BufferUtils/blob/main/tests/README.md)
for the Rust comparison, benchmarks, coverage and native race tests.
Licensed under [Apache 2.0](https://github.com/moonbit-community/BufferUtils/blob/main/LICENSE).
