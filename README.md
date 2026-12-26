# BufferUtils

BufferUtils is a pre-1.0 MoonBit library for shared immutable byte ranges,
copy-on-write mutable buffers, and composable synchronous and asynchronous
streaming I/O. The 0.40 release intentionally breaks the 0.37 source API and
does not provide a deprecation layer.

The current source version is `0.40.0-rc.3`. This repository does not publish
packages or create releases automatically.

This candidate uses `moonbitlang/core/async` and 64-bit stream progress.
Review the [migration guide](docs/MIGRATION.md) and [rc.3 audit](docs/RC3.md)
before upgrading. Mooncakes 0.37.0 predates these changes.

## Packages

| Package | Public role | Target |
| --- | --- | --- |
| `buffer` | `SharedBytes`, `BytesMut`, `Buf`/`BufMut`, and zero-copy range operations | native, JS, Wasm, Wasm GC |
| `io` | fallible synchronous I/O traits, buffering, seeking, and adapters | native, JS, Wasm, Wasm GC |
| `async_io` | cancellation-aware async traits, buffering, duplex, and copy | native |
| `native` | blocking files, TCP, mmap, and structured socket addresses | native |

The maintained MoonBit packages live under `src/`; their public import paths
remain `ZSeanYves/bufferutils/{buffer,io,async_io,native}` because `moon.mod`
uses `src` as the module source root. The root `bench/` directory contains
only the Rust reference project and committed benchmark data; MoonBit benchmark
entry points are `src/bench` and `src/bench_async`.

Use the portable packages by default. The `native` package is an explicit
operating-system boundary and requires the native target.

## Quick start

```moonbit
let mutable = @buffer.BytesMut::new(capacity=32)
mutable.put_u16_be(0x1234U.to_uint16())
mutable.put_utf8("MoonBit")
let bytes = mutable.freeze()
let prefix = bytes.slice(0, 2)
let cursor = bytes.cursor()
let value = cursor.get_u16_be()
```

`SharedBytes::from_fixed_array` copies the selected range. The unsafe
`unsafe_adopt_fixed_array` constructor is only for an allocation exclusively
owned by the caller; the source array must not be mutated while any derived
value is reachable. `SharedBytes` is immutable: `clone`, `slice`, `split_at`,
and `freeze` share storage. Use `bytes.cursor()` for consuming reads;
`SharedBytesSplit::prefix` and `suffix` expose split ranges without a tuple
allocation. Mutable aliases detach with copy-on-write.

Synchronous `BufReader::lines` and `split` are lazy cursors:

```moonbit
let reader = @io.BufReader::new(@io.MemoryReader::new(b"one\ntwo\n"))
let lines = reader.lines()
while lines.next() is Some(line) {
  process(line)
}
```

Keep synchronous payloads in shared ownership when a caller does not need a
materialized `Array` or Core `Bytes`:

```moonbit
let bytes = @io.read_to_shared_bytes(reader)
@io.write_all_shared(writer, bytes)
```

The existing `read_to_end` and `write_all_bytes` APIs remain available.

The async package provides the same additive ownership path without changing
the required async traits:

```moonbit
let bytes = @async_io.read_to_shared_bytes(reader)
@async_io.write_all_shared(writer, bytes)
```

On native, `SharedBytes::from_bytes(view)` retains immutable Core bytes.
An async memory reader, a duplex queue and a fresh memory writer can pass
adjacent ranges through `copy` and `to_shared_bytes()` without copying payloads.
Small ranges can keep a large allocation alive. Use `read_to_end` for Core
`Bytes`, or `copy` with a streaming sink for large transfers.

Blocking files and TCP streams accept a mapped range with `write_mapped`.
Handle short writes. This avoids a temporary MoonBit array. Ordinary file
and socket copies still use a bounded buffer. See the [copy boundaries](docs/ARCHITECTURE.md).

## API policy

The generated `pkg.generated.mbti` files are the authoritative public surface.
Each package has exactly one canonical interface file; numbered or editor
backup copies are rejected by repository hygiene checks. The four compatibility
packages are `buffer`, `io`, `async_io`, and `native`; examples and benchmarks
remain non-core executable artifacts.
Naming follows lower snake case for methods and fields, PascalCase for types,
`Async` for asynchronous counterparts, and `Native` for operating-system
resources. `get_ref`/`get_mut` borrow the wrapped value; `into_inner` consumes
the wrapper. Views are borrowed until the next operation on their owner.

Copy evidence is collected by benchmark-only fixtures and structural
instrumentation. The release API does not expose allocation, backing identity,
reference counts, detach state, or benchmark counters. The `examples` package
is executable documentation and is outside the compatibility promise of the
four core packages.

The stable scope includes typed 8/16/32/64-bit integer and floating-point
helpers, short-progress and error contracts, lazy cursors, vectored fallback,
buffer recovery, bounded in-memory duplex, and native close safety. TLS,
compression, UDP, codec frameworks, io_uring, Rust ownership equivalence,
u128/i128, and uninitialized-memory APIs are outside 0.40.

## Verification and evidence

```bash
moon fmt --check
moon info --target all
scripts/normalize_interfaces
git diff --exit-code
moon check --target all --deny-warn
moon test --target all --deny-warn
moon doc --frozen
scripts/check_repository_hygiene
scripts/check_api_surface
scripts/check_critical_contracts
```

CI additionally enforces overall coverage of at least 95%, at least 90% for
each core package, sanitizer race checks, structural benchmark counters, and
per-case MoonBit/Rust ratio regression gates. These gates do not claim that
MoonBit throughput must equal Rust throughput.

Start with the [documentation index](docs/README.md). It links the
[architecture and contracts](docs/ARCHITECTURE.md), the staged
[maintenance plan](docs/MAINTENANCE_PLAN_0.40.md), the reproducible
[performance evidence](docs/PERFORMANCE.md), the combined
[migration guide](docs/MIGRATION.md), and the manual
[release procedure](docs/RELEASE.md).
