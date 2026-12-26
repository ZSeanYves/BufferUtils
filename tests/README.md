# Verification

Run from the module root with a recent MoonBit toolchain, Node.js, a C
compiler and stable Rust. Rust is used only by the independent comparison
program. The library and its package tests need no third-party modules.

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
moon test --target native --release --deny-warn
moon doc --frozen
moon run tests/compare.mbtx --deny-warn
```

For changes to public APIs, run `moon info --target all` and inspect the
generated interfaces. Format with `moon fmt`, `moon -C tests/consumer fmt`
and `moon fmt tests/compare.mbtx tests/coverage.mbtx`. Use
`cargo fmt --manifest-path tests/rust/Cargo.toml` for the reference.

## What is checked

- **Package tests** exercise boundary and failure behavior including retained
  snapshots under randomized edits, every split of a binary field, partial
  writes, invalid backend counts, seek overflow, cancellation, loopback TCP,
  mapped-view lifetimes and copy-to-self. Files live in isolated temporary
  directories and listeners bind to an ephemeral port.
- **Consumer** is a separate MoonBit module. `tests/moon.work` resolves the
  checkout during development. Its portable example tests every packet cut
  on all four backends. Its native executable uses all four public packages.
  To test an installed release, copy `tests/consumer` outside the workspace,
  run `moon update` there and pass that directory after `--` to the comparison
  command. The CI workflow's `registry` input does this on all three systems.
- **Rust comparison** checks content after each edit and compares the
  retained snapshot as well. It also checks split-field decoding, buffered
  records and seeks, limited and chained input, cursor gaps and the amount
  accepted before and after a partial duplex read. The final mapped range
  is compared with an ordinary Rust byte slice. Both programs emit complete
  records. A mismatch identifies the first differing line.
- **Coverage** measures MoonBit instrumentation points on Native. Run the
  following commands in sequence. The thresholds are 95% overall and 90%
  for each public package and the internal packages together.

```sh
moon coverage clean
moon test --target native --enable-coverage --deny-warn
moon run tests/coverage.mbtx --deny-warn
```

- **C bindings** are exercised by the native suite. The sanitizer jobs run
  that suite with ASan + UBSan and separately with TSan on macOS. They link
  [native.c](native.c) to the same runtime and bindings to race concurrent
  operations against close, force descriptor reuse and check hard-link
  identity. See the [workflow](../.github/workflows/ci.yml) for the Clang
  commands. These checks complement the Linux, macOS and Windows jobs.

## Benchmarks

The comparison command also runs both release benchmarks. Each reports the
median time per workload over seven batches after warm-up. CI compares the
workload names and checksums. Compare timings on the same idle machine and
record `moon version --all` and `rustc --version` alongside the results.

| Workload | One timed iteration |
| --- | --- |
| slice | Create one million 64-byte views and read the last byte of each |
| u32 | Write and read 262,144 little-endian integers |
| read-to-end | Rewind a 4 MiB cursor and collect the input |
| buffered-write | Feed 65,536 writes of 63 bytes into an 8 KiB buffer and flush |
| async-copy | Copy an immutable 4 MiB range to an in-memory output |
| async-buffered-copy | Repeat through a buffered reader with an independent output allocation |
| duplex | Alternate 1,024 writes and exact reads of 4 KiB |

In `async-copy`, adjacent MoonBit ranges can share the input allocation.
The Rust destination is a fresh `Vec`. Use `async-buffered-copy` to compare
paths that materialize both outputs. Microbenchmarks do not measure disk,
network latency or full application throughput.

## Design references

- [BytesMut storage reclamation](https://docs.rs/bytes/latest/src/bytes/bytes_mut.rs.html)
  motivates shifting an exclusive allocation only after consuming at least
  as much as remains. This bounds repeated movement. A snapshot keeps its
  backing immutable even if only a small range is visible.
- [Rust buffered writing](https://doc.rust-lang.org/std/io/struct.BufWriter.html)
  motivates retaining unwritten data on a failed drain. The synchronous and
  asynchronous adapters use the same live interval, while only the latter
  has to commit progress across suspension points.
- [Tokio duplex](https://docs.rs/tokio/latest/tokio/io/fn.duplex.html) and
  [bidirectional copy](https://docs.rs/tokio/latest/tokio/io/fn.copy_bidirectional.html)
  inform the per-direction byte limit and half-close behavior. Explicit
  cancellation handling belongs to the MoonBit adapters.
- [MoonBit native FFI](https://docs.moonbitlang.com/en/latest/language/ffi.html)
  defines the boundary for borrowed arrays and external objects.
  [Windows file identity](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getfileinformationbyhandle)
  and [POSIX mapping constraints](https://man7.org/linux/man-pages/man2/mmap.2.html)
  explain why copy checks open handles and mapped inputs must remain stable.
