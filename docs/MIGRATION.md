# BufferUtils Migration Guide

0.40 is pre-1.0 and intentionally has no deprecation layer. The generated
interfaces and the current README are authoritative for the final RC.

## 0.40.0-rc.2 to 0.40.0-rc.3

Remove the standalone `moonbitlang/async` dependency. Change its package
imports to `moonbitlang/core/async` and the corresponding subpackages, including
`fs` and `socket`. The adapters now implement traits for the Core runtime
types. Qualify imported members in blackbox tests, including trait calls
such as `@io.Read::read`.

- Update explicit types for `copy`, both bidirectional copy functions,
  `CopyProgress.bytes_copied`, `IoFailure.progress`, `IoError::progress`,
  `add_progress` and the `io_error` progress argument to `Int64`. Use
  `count.to_int64()` when adding a single read or write. Buffer lengths,
  indexes and individual read/write counts remain `Int32`.
- `Read::take_remaining_shared`, `AsyncRead::try_read_shared` and both
  `write_shared` trait methods have defaults. A shared reader returning
  `None` must leave its input untouched. A successful async handoff returns
  up to the requested size, with an empty range indicating EOF for a
  positive request. A shared sink may retain the range. Plain writes must
  release their borrow before returning.
- `AsyncMemoryReader.data` and the duplex queue now hold `SharedBytes`.
  Use constructors and `read_shared` or `to_shared_bytes` for ownership
  transfer. Core bytes supplied to `SharedBytes::from_bytes` must stay
  immutable, including any underlying array reinterpreted by unsafe code.
- The new `AsyncRead::poll_read`, `AsyncRead::poll_read_shared`,
  `AsyncWrite::poll_write` and `AsyncWrite::poll_write_shared` methods
  default to `None`. Existing implementations can keep their async methods.
  Opt in when an operation can complete without blocking. For a nonempty
  request, `Some(0)` or an empty shared range indicates EOF on reads.
  A drain treats a zero write as `WriteZero`. A successful short write
  commits just its prefix. Never retain a borrowed buffer.
- `None` leaves the bytes untouched and registers no wakeup. Await the
  corresponding async method once instead of polling in a loop. For shared
  reads, `poll_read_shared` returning `None` defers to `try_read_shared`.
  Only when that async method returns `None` does `copy` switch to scratch
  storage. A specialized shared writer should implement the shared hook
  separately so it can keep the accepted range.

- `BytesMut` writable callbacks edit temporary storage. Use their returned
  result after the call and avoid resizing the receiver inside the callback.
- `BufReader::into_shared_parts` and `BufWriter::into_parts` transfer the
  buffered data and reset the wrapper. Async extraction returns a snapshot.
- `async_io::copy` now flushes at EOF, so handle a possible flush error.
  Cancellation can stop a buffered flush between short writes. Retry the
  same wrapper to drain the remaining tail.
- Async file opens now use structured I/O errors. `copy_file` requires
  regular files and rejects a destination referring to its source. It can
  stream files over 2 GiB. Failure or cancellation can leave a partial file.

## 0.37 to 0.40

### Fixed-array construction

`SharedBytes::from_fixed_array` now validates and copies the selected range.
The call shape is unchanged:

```moonbit
let shared = @buffer.SharedBytes::from_fixed_array(storage, 0, length)
```

Code with exclusive backing ownership may use:

```moonbit
let shared = @buffer.SharedBytes::unsafe_adopt_fixed_array(storage, 0, length)
```

After adoption, the caller must never mutate `storage` while the value or any
derived range remains reachable.

### Lazy lines and split

Eager arrays became cursors:

```moonbit
let lines = reader.lines()
while lines.next() is Some(line) {
  process(line)
}

let fields = reader.split(b',')
while fields.next() is Some(field) {
  process(field)
}
```

Line terminators and delimiters follow the contracts in
[ARCHITECTURE.md](ARCHITECTURE.md). I/O and UTF-8 errors are raised by the
individual `next()` operation.

### Trait and naming changes

Typed `Buf`/`BufMut` and async helpers are provided as defaults. Existing
implementations normally need no changes. Use the trait-qualified form when a
custom type has a conflicting method name.

Equivalent asynchronous names use `Async`, pending data is named
`buffered_len`, memory writers expose `to_bytes`, and progress fields use
`bytes_copied`.

Port-only native methods remain available; structured `local_addr()` and
`peer_addr()` should be preferred when family and host information matter.

## 0.40.0-rc.1 to rc.2

### Synchronous shared streaming

Use the additive shared path when the result should remain in BufferUtils
ownership:

```moonbit
let bytes = @io.read_to_shared_bytes(reader)
@io.write_all_shared(writer, bytes)
```

`read_to_end(reader, array)` remains the append-to-caller-array API, and
`write_all_bytes` remains the Core `Bytes` API. `Read` and `Write` implementers
do not need changes because their required methods are unchanged.

`BufReader::into_shared_parts`,
`BufMutWriterAdapter::into_shared_bytes`,
`MemoryReader::from_shared`, and `MemoryWriter::to_shared_bytes` preserve
shared ranges. Their existing `into_parts`, `into_inner`, `new`, and `to_bytes`
counterparts retain the previous materializing or wrapper-return behavior.

### Asynchronous shared streaming

Async callers can retain the final accumulation in shared storage and write a
shared range without changing existing `AsyncRead` or `AsyncWrite`
implementations:

```moonbit
let bytes = @async_io.read_to_shared_bytes(reader)
@async_io.write_all_shared(writer, bytes)
```

`@async_io.read_to_end` and `@async_io.write_all` retain their Core `Bytes`
contracts. `write_shared` performs one write and reports short progress;
`write_all_shared` retries short writes. Both extract the backing Core `Bytes`
and absolute offset before the first await, so no borrowed `BytesView` crosses
an async suspension point.

### Consuming reads moved to `BytesCursor`

Before:

```moonbit
let value = bytes.get_u32_be()
let prefix = bytes.split_to(4)
```

After:

```moonbit
let cursor = bytes.cursor()
let value = cursor.get_u32_be()
let prefix = cursor.split_to(4)
```

`SharedBytes` is now immutable and does not implement `Buf`. Pass
`bytes.cursor()` to `BufChain`, `BufTake`, and `BufReaderAdapter` when
consumption is required.

### Range operations

| Old operation | Current operation |
| --- | --- |
| `bytes.truncate(n)` | `bytes.prefix(n)` |
| `bytes.split_off(n)` | `bytes.split_at(n).suffix()` |
| `bytes.split_to(n)` | `bytes.cursor().split_to(n)` |
| `bytes.copy_to(dst)` | `bytes.cursor().copy_to(dst)` |
| `bytes.get_u32_be()` | `bytes.cursor().get_u32_be()` |
| `bytes.get_utf8(n)` | `bytes.cursor().get_utf8(n)` |

`split_at` returns `SharedBytesSplit`. Use `prefix()` and `suffix()` to keep
the range-only path allocation-free; use `into_parts()` when a tuple is needed.

### Ownership behavior

`BytesMut::freeze` still returns an immutable value. Later mutable writes detach
through COW when a frozen or aliased range is reachable. `from_fixed_array`
remains the safe copying constructor; `unsafe_adopt_fixed_array` is the only
explicit adoption boundary.

## Verification after migration

### PR-05 diagnostic API removal

The public call-count and syscall getters on `BufReader`, `BufWriter`,
`MemoryReader`, `MemoryWriter`, `NativeFile`, and `NativeTcpStream` are removed.
`CopyProgress` now contains only `bytes_copied`; its `read_calls` and
`write_calls` fields are also removed. These values were implementation
diagnostics and could change with buffering, runtime, or platform behavior.

Replace counter assertions with contract assertions for committed bytes,
ordering, progress, errors, and close state. Performance or structural probes
must own their counters inside benchmark or test fixtures. See
`API_REVIEW_PR05.md` for the complete removal and rollback decision.

```bash
moon fmt --check
moon info --target all
scripts/normalize_interfaces
git diff --exit-code
moon check --target all --deny-warn
moon test --target all --deny-warn
moon doc --frozen
```
