# Architecture and Contracts

## Product boundary

BufferUtils is not a replacement for a generic MoonBit array or string
container. Its core contract is:

> Shared immutable byte ranges and copy-on-write mutable buffers, integrated
> with composable synchronous and asynchronous streaming I/O.

The library owns byte ownership and stream-progress contracts. It does not
emulate Rust's ownership type system, and it does not claim every path is
zero-copy.

## Package boundaries

| Package | Source path | Responsibility | Targets |
| --- | --- | --- | --- |
| `buffer` | `src/buffer` | Shared ranges, mutable buffers, cursors, `Buf` and `BufMut` | all supported targets |
| `io` | `src/io` | Fallible synchronous read/write, buffering, seek, and adapters | all supported targets |
| `async_io` | `src/async_io` | Cancellation-aware async traits, buffering, duplex, and copy | native |
| `native` | `src/native` | Files, TCP, mmap, OS errors, and close safety | native |
| `examples` | `src/examples` | Executable documentation | native |
| `bench`, `bench_async` | `src/bench`, `src/bench_async` | Benchmark-only executables and evidence instrumentation | native |

`moon.mod` declares `src` as the module source root, so the source path is
not part of any public import path.

`native` is an operating-system boundary. Its external resources are not
ordinary `SharedBytes` backing storage. `examples` and the benchmark packages
are outside the compatibility promise of the four core packages.

## Ownership model

### `SharedBytes`

`SharedBytes` is an immutable `#valtype` containing a shared backing allocation
and a visible `[start, end)` range. `clone`, `slice`, `prefix`, `suffix`, and
`split_at` do not mutate the source or copy payload bytes on the supported hot
path.

`SharedBytes` does not implement `Buf` and has no consuming methods. Use
`bytes.cursor()` when a read operation needs a mutable position.

On native, `from_bytes` transfers one owned reference through the common
`moonbit_bytes_t` representation of Core `Bytes` and `FixedArray[Byte]`.
The C function leaves the reference count and the runtime header untouched.
The backing is private, marked immutable and detached before a write. Keep
the original bytes immutable, especially when using unsafe reinterpretation.
A small slice retains its full backing.

### `BytesMut`

`BytesMut` is the mutable construction and accumulation type. `freeze()` returns
an immutable `SharedBytes` snapshot without copying. A later mutation detaches
the smallest required mutable range when a frozen or aliased backing is
reachable. Earlier snapshots remain unchanged.

A zero-capacity buffer can adopt the first shared range when its backing fits
the capacity limit. Adjacent ranges from the same allocation extend the visible
range. Unrelated writes and preallocated buffers may require a copy.

`with_writable` edits a temporary copy. `with_spare_capacity` stages a fresh
array and commits its initialized prefix. These allocations prevent retained
mutable views from changing frozen data. Do not resize or split the receiver
inside either callback.

### `BytesCursor`

`BytesCursor` owns a position independent of its source `SharedBytes`. It is the
only byte-range type intended to advance, split consumptively, copy out, or run
typed `get_*` helpers.

## Copy boundaries

| Operation | Contract |
| --- | --- |
| `SharedBytes::from_bytes` | Retains immutable Core bytes on native. Other targets copy the visible range once |
| `SharedBytes::from_array` | Copies the array view |
| `SharedBytes::from_fixed_array` | Validates and copies the selected range |
| `unsafe_adopt_fixed_array` | Explicit unsafe adoption; caller must not mutate the backing |
| `SharedBytes::as_bytes_view` | Borrowed view; no payload copy |
| `BytesMut::freeze` | Shared immutable snapshot; no payload copy |
| Sync and async `read_to_shared_bytes` | Accept shared storage or read into a fixed array. Growth and joining unrelated ranges can copy |
| Sync and async `write_shared` / `write_all_shared` | Pass an owned range to a capable sink. The default borrows Core bytes for one write |
| `SharedBytes::to_array` | Copies into a mutable array |
| `SharedBytes::to_bytes` | Owned Core bytes. A full range may reuse the immutable backing |
| `AsyncDuplexStream::write` | Copies the accepted range before enqueueing |
| `BufRead::fill_buf` | Borrowed internal reader storage until the next reader operation |
| Duplex shared write and `read_shared` | Queue and return immutable ranges without copying payloads |
| `MappedBytes::copy_range` | Explicit materialization from an mmap view |
| `MappedBytes` read and search | Reads copy once to the caller's buffer. Search scans the mapping in place |
| `NativeFile::write_mapped` and `NativeTcpStream::write_mapped` | One blocking write from a locked mapping. The OS may copy and short writes are possible |

The public API must not call a path zero-copy when it crosses one of these
explicit materialization boundaries.

## Borrowed-view inventory

Borrowed values are valid only for the lifetime stated in this table. They are
not ownership transfers and must not be stored for later use unless the caller
materializes them explicitly.

| API | Borrowed value | Valid until |
| --- | --- | --- |
| `SharedBytes::view` | `ArrayView[Byte]` | The backing `SharedBytes` remains reachable; the view is read-only |
| `SharedBytes::as_bytes_view` | `BytesView` | The backing `SharedBytes` remains reachable; the view is read-only |
| `BytesMut::view` | `ArrayView[Byte]` | The next mutation that may detach or rebase the buffer |
| `BufRead::fill_buf` | `ArrayView[Byte]` | The next operation on the same reader |
| `BufReader::buffer` / `BufWriter::buffer` | `ArrayView[Byte]` | The next operation that changes the wrapper buffer |
| `AsyncBufRead::fill_buf` | `ArrayView[Byte]` | The next operation on the same async reader; never across an async suspension |

Use `to_array`, `to_bytes`, or `SharedBytes::clone` when a value must outlive
the stated boundary. A borrowed view must never be used to infer ownership or
to mutate the source.

## Materialization inventory

Every payload copy is explicit in the API and evidence:

| Boundary | Result | Reason |
| --- | --- | --- |
| `SharedBytes::from_array` / `from_fixed_array` | owned immutable backing | safe construction copies caller-owned data |
| `SharedBytes::to_array` / `to_bytes` | mutable array or immutable Core bytes | only the mutable array always requires a copy |
| `BufReader::into_parts` / `AsyncBufReader::into_parts` | owned `Bytes` remainder | wrapper storage must leave the reader |
| `BufReader::into_shared_parts` | owned `SharedBytes` remainder | synchronous wrapper storage transfers directly |
| `BufWriter::into_parts` | owned `SharedBytes` remainder | transfers pending storage and resets the buffer |
| `AsyncBufWriter::into_parts` | independent `SharedBytes` snapshot | copies the pending range, leaving the writer unchanged |
| `MappedBytes::copy_range` | owned `Bytes` | mmap lifetime must not escape the native owner |
| `BytesMut` detach or growth | new mutable backing | COW protects immutable snapshots and aliases |

Benchmark copy evidence distinguishes `fixture-observed`, `unavailable`, and
native syscall counters. It must never convert a payload size into a claimed
internal copy count.

## Synchronous and asynchronous I/O

`Read` and `Write` classify invalid ranges, short progress, `Interrupted`, EOF,
`WriteZero`, and backend contract violations. `read_exact` and `write_all`
retry ordinary short progress and report cumulative progress on failure.
Reader and writer implementations may use source and destination arrays
only for the duration of the call. This also applies to async operations.
Copy any retained input, since the caller can immediately reuse the storage.

`BufReader` and `BufWriter` own user-space buffering. `flush` drains the user
buffer. Native durability requires `sync_all` or `sync_data`. Transferring
storage with `BufReader::into_shared_parts` or `BufWriter::into_parts` installs
a fresh empty buffer so later calls through an alias cannot change the result.

`Read::take_remaining_shared` transfers all remaining input when possible.
`AsyncRead::try_read_shared` transfers at most one requested chunk. The
default `None` leaves the stream untouched. Readers must release the caller's
destination before returning since a completed allocation can become immutable.
Writers receiving plain bytes must release the borrowed range before returning
since the producer may immediately refill that storage.

`AsyncRead` and `AsyncWrite` preserve the same progress and error meanings
while adding pending and cancellation behavior. One read chunk in
`async_io::copy` is a cancellation-protected unit; all short writes and the
committed byte count for that chunk complete inside the same protection region.
The destination is flushed at EOF. A successful write counts bytes accepted
by the next writer, which can still be buffered. In `duplex`, capacity bounds
one write chunk. Each direction has one queue slot and can also hold a
partially consumed chunk at its reader.

`copy`, bidirectional copies, `copy_file` and I/O error progress use `Int64`.
Individual buffers and single transfer counts still use `Int32`. A flush
failure at EOF reports the total accepted by the writer. That count does
not imply durability or delivery to a peer.
`copy_file` checks regular files and compares open file identities before
truncating its destination. It overwrites in place. An error or cancellation
can leave a partial file. Use a temporary destination and an appropriate
rename strategy when readers must see a complete file.

Core async file and TCP adapters use `BinaryReader::read_into` for positive
lengths and `BinaryWriterImpl::raw_write_impl` on unbuffered handles to expose
short writes. Generic copy reuses one scratch buffer. Shared readers let
`copy` avoid allocating that buffer. `write_all_shared` protects each short
write against cancellation. The default shared writer extracts the backing
Core bytes and absolute offset before awaiting. No borrowed view crosses an
await. `copy_file` does not request a disk sync or use a kernel offload.

## Native safety

Each native file, socket, listener, and mmap view owns an independent external
object with platform locking and idempotent close state. There is no global
handle registry or global last-error slot. Mmap slices retain their owner;
closing a parent does not invalidate a live child view.

Serialize operations and close on each handle. Close-race tests exercise
specific paths. Blocking calls may hold the handle lock, and concurrent
close is not a supported way to interrupt them. Keep mapped files stable
for the lifetime of every view, including slices. External truncation can
invalidate a mapping.

`write_mapped` locks the view before the file or socket, releases both after
one synchronous write and leaves the view cursor untouched. A mapped pointer
never becomes a MoonBit array or crosses a suspension point.

Native errors map to portable `IoErrorKind` values while raw platform codes
remain diagnostic. Callers must close resources on success, error, and
cancellation. ASan/UBSan and TSan validate the same C layer used by release
builds.

## External resource lifetime inventory

| Resource | Owner | Child/lifetime rule | Close contract |
| --- | --- | --- | --- |
| `NativeFile` | `NativeFile` handle | no byte view borrows the file after close | idempotent `Close`; close on success, error, and cancellation |
| `NativeTcpStream` | stream handle | local and peer addresses are snapshots, not handle aliases | shutdown and close are independent, idempotent operations |
| `NativeTcpListener` | listener handle | accepted streams own their handles independently | closing the listener does not close accepted streams |
| `MappedBytes` | mmap owner/view | slices retain the owner; a child keeps its mapping alive | parent and child closes are idempotent |
| async native wrappers | wrapped native resource | wrapper close delegates exactly once to the underlying resource | pending or cancelled operations must still release the resource |

No public shared-byte type owns an OS handle. Native resources and immutable
byte ranges remain separate ownership domains.

## API and naming rules

- Types and error variants use PascalCase.
- Methods and fields use lower snake case.
- `Async*` is reserved for asynchronous wrappers and endpoints.
- `Native*` is reserved for OS resources.
- `get_ref` and `get_mut` borrow a wrapped value; `into_inner` consumes it.
- `*_view` and `buffer()` return borrowed views.
- `to_array` and `to_bytes` name explicit materialization.
- `unsafe_` is mandatory for unsafe adoption boundaries.
- `*_calls` and `*_syscalls` are diagnostic names, not correctness state.

Generated interfaces are the public API source of truth. Public counters and
benchmark fixtures should not become permanent compatibility obligations.

`docs/API_ALLOWLIST.txt` is the exact reviewed public surface generated from
the four compatibility-package interfaces. `scripts/check_api_surface`
regenerates it in memory, writes `.tmp/API_SURFACE_DIFF.md`, and fails on any
undeclared addition, removal, or signature change. `scripts/check_api_names`
enforces the rules above and keeps `SharedBytes`, native mmap owners, and native
socket owners in visibly separate ownership domains. `docs/API_EVIDENCE.tsv`
must cover every public owner; its checker requires a generated documentation
section, all public methods, trait methods, fields, and enum variants in that
section, and a focused test or executable example. An intentional API change
must update the implementation, generated interfaces, allowlist, API review,
migration note, and evidence in the same PR.

## Rust parity inventory

The comparison covers Rust `std::io`, `bytes` and Tokio at the
[benchmark versions](PERFORMANCE.md). The inventory is capability-based.

Implemented capabilities include immutable shared ranges, safe and unsafe
construction boundaries, visible-byte value semantics, mutable freeze/COW,
typed `Buf`/`BufMut`, synchronous buffered I/O, lazy lines/split cursors,
buffer adapters, async buffering and duplex, cancellation-aware copy,
structured socket addresses, and native close safety.

The following remain explicitly excluded:

- Rust ownership and borrowing type-system equivalence
- Uninitialized spare-capacity APIs
- `u128`/`i128` helpers unavailable in the supported MoonBit surface
- TLS, compression, UDP, codec frameworks, and io_uring
