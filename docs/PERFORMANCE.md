# Performance Evidence and Benchmark Method

## Scope

See the [rc.3 review](RC3.md) for local measurements after the Core async
migration. The Rust comparison's `async_copy` uses a repeating reader and a
counting writer. Both fixtures copy bytes. The shared memory-to-duplex path
has independent backing-identity tests. The two paths answer different
questions about performance.

Performance evidence separates library behavior from benchmark fixtures, MoonBit
runtime/compiler cost, async scheduling, operating-system variance, and shared
runner noise. Passing a regression gate does not mean that BufferUtils equals
Rust.

The comparison uses Rust 1.101.0, `bytes` 1.12.2, and Tokio 1.55.0. MoonBit is
the latest nightly installed by the CI runner, whose complete identity is
uploaded with each artifact.

See the [December 2026 audit](AUDIT_2026-12-26.md) for the local macOS arm64
comparison with these versions. The committed baseline remains specific to
Ubuntu x86-64.

## Synchronously ready async copy

[Tokio's copy loop](https://docs.rs/tokio/latest/src/tokio/io/util/copy.rs.html)
advances a cursor after each successful write. Its
[reader](https://docs.rs/tokio/latest/tokio/io/trait.AsyncRead.html) and
[writer](https://docs.rs/tokio/latest/tokio/io/trait.AsyncWrite.html)
arrange a wakeup on pending I/O. BufferUtils keeps the same committed-prefix
rule. The [optional synchronous methods](MIGRATION.md) leave scheduling to
the existing Core async operations. A pending write resumes at the first
unwritten byte, with cancellation protected until that chunk is complete.
File and TCP adapters still use Core's async controller.

The [copy loop](../src/async_io/ops.mbt) processes ready chunks inside
ordinary functions. In a native experiment, putting the same decisions
inside an async loop still allocated seven objects per ready chunk.
Following the goal of [cooperative scheduling](https://docs.rs/tokio/latest/tokio/task/coop/index.html),
each copy checks cancellation after complete chunks and yields every
4,096 chunks. This is a local scheduling choice. A yield every 128 chunks
cost more than the saved work on the 1 KiB macOS fixture.

Apple M4, MoonBit nightly `c15c49a0e`, Rust 1.101.0 and Tokio 1.55.0.
The columns show milliseconds per 640 MiB sample, using the median of three
batch medians. Each batch used 10 warmups and 30 measured samples. All four
columns have identical byte and call counts, including two payload copies.
The 1 MiB input is transferred in 8 KiB chunks.

| Input | 4b20228 | Async fallback | Ready | Rust |
| --- | ---: | ---: | ---: | ---: |
| 1 KiB × 655,360 | 60.89 | 65.49 | 22.13 | 16.63 |
| 1 MiB × 640 | 21.42 | 21.77 | 16.65 | 16.36 |

The 1 KiB fallback cost increased by 7.5% in this run. Its nine recurring
object allocations per chunk stayed unchanged. Using the generated-C
counter described below on 983,040 nonempty chunks, ordinary ready copy
had no per-chunk allocation sites. The 240 scheduling yields accounted for
2,400 recurring objects, including scheduler work. Setup, EOF, payload
arrays and object headers are excluded. The separate memory-to-memory shared
path retained the original backing and still allocated a 16-byte optional
range per read on this compiler.

Use `moon run src/bench_async --target native --release -- 1 async_copy_ready`
for the opt-in sample. It uses the `async_copy` iteration map when present.
CI stores its three batches separately in `moonbit-ready-*.csv` with the
same sample quality and copy checks. The original `async_copy` comparison
still exercises both default implementations against the existing Rust gate.

## Async copy allocation study at 4b20228

The [previous Linux run](https://github.com/ZSeanYves/BufferUtils/actions/runs/51949521282/job/160618076402)
at `cf05caa` passed the ratio gate. The 1 KiB and 1 MiB ordinary copy ratios
were 11.26 and 2.20. The Callgrind profile attributed about 34% of the
instructions to object destruction and scanning across both sizes.

Like [Tokio's copy loop](https://docs.rs/tokio/latest/src/tokio/io/util/copy.rs.html),
the [MoonBit loop](../src/async_io/ops.mbt) keeps progress across suspensions.
One private record holds both endpoints, the total and any scratch buffer.
Each path reuses a write closure. A short write resumes with the outstanding
suffix before the next cancellation check. The reader can still suspend and
be cancelled. A shared source can switch to the scratch path without losing
the committed count.

On Apple M4 with MoonBit nightly `c15c49a0e`, an instrumented copy of the
generated release C counted calls to `moonbit_malloc` by allocation site.
With 16,384 inputs of 1 KiB and 64 of 1 MiB per sample, 10 warmups and 30
samples, the ordinary ready stream transferred 983,040 nonempty chunks.
Recurring allocations per chunk fell from 13 to 9 and requested object bytes
from 824 to 288. These counts exclude object headers, backing arrays, setup
and EOF. Four allocations per chunk still belong to cancellation protection.

Uninstrumented release binaries were run in alternating order for three
batches per version on the same machine. Each cell below is the median of
the batch medians in milliseconds. Compare within rows only.

| Work per sample | cf05caa | Optimized |
| --- | ---: | ---: |
| Ordinary copy, 655,360 inputs of 1 KiB | 104.03 | 61.58 |
| Ordinary copy, 640 inputs of 1 MiB | 26.97 | 21.79 |
| Shared memory, 65,536 chunks of 1 KiB | 12.55 | 5.38 |
| Shared memory, 65,536 chunks of 8 KiB | 12.69 | 5.49 |
| Duplex, 4 × 1 MiB, capacity 257 bytes | 151.56 | 144.78 |
| Duplex, 4 × 1 MiB, capacity 8,192 bytes | 45.41 | 39.76 |

Only the ordinary rows use the Rust comparison fixture. The local shared
and duplex probes checked backing identity and length, with an offset of 7
for duplex. A separate [borrowed C FFI](https://docs.moonbitlang.com/en/latest/language/ffi.html)
trial replaced the buffered writer's checked blit with `memmove`. At 16,
64 and 1,024 bytes per write it saved 1.6–3.4% in this test. The library
keeps Core's checked operation. Borrowed duplex writes use
`BytesView::to_fixedarray` to create an independent queue entry even when
the range spans the source.

## Historical CI result with Rust 1.97.1, `bytes` 1.12.1 and Tokio 1.53.1

The complete final run was [31311385990](https://github.com/ZSeanYves/BufferUtils/actions/runs/31311385990).
All validation, sanitizer, coverage, contract, and performance jobs passed.
The following are MoonBit/Rust median ratios from its three calibrated batches;
below `1.0` means MoonBit was faster for that case.

| Case | Ratio | Interpretation |
| --- | ---: | --- |
| Shared clone, 1 KiB / 1 MiB | `0.047 / 0.047` | O(1) shared range operation |
| Shared slice, 1 KiB / 1 MiB | `0.043 / 0.043` | O(1) shared range operation |
| Shared split, 1 KiB / 1 MiB | `0.088 / 0.089` | O(1) split descriptor and ranges |
| Raw read, 1 KiB / 1 MiB | `1.18 / 0.75` | small-call cost vs bulk advantage |
| Buffered bypass | `0.76 / 0.84` | near or better than Rust in this workload |
| Buffered small read, 1 KiB / 1 MiB | `1.76 / 1.66` | trait and call-boundary cost remains |
| Buffered small write, 1 KiB / 1 MiB | `2.45 / 2.13` | repeated boundary and copy cost remains |
| Raw small write, 1 KiB / 1 MiB | `1.72 / 1.67` | call/result overhead dominates |
| Short write | `1.74` | repeated progress boundaries remain |
| Vectored fallback / bulk | `1.86 / 2.75` | descriptor and dispatch cost remains |
| Async copy, 1 KiB / 1 MiB | `8.90 / 1.99` | async frame and scheduler cost remains |

These ratios are evidence from one final CI run, not a universal performance
score. The committed Ubuntu baseline is a regression guard and is intentionally
not a claim of Rust parity.

## Measurement rules

Build MoonBit and Rust binaries once, outside timing and RSS collection. Execute
the generated binaries directly. Each case uses identical payload, chunk,
buffer size, operation order, warmups, samples, and shared iteration count.

Each final case performs 10 warmups and 30 measured samples. The setup is outside
the timer; counters are read after timing. A pilot calibrates each case to a
minimum signal, and the larger implementation count is shared by both sides.
MoonBit and Rust run as adjacent processes with alternating order.

The synchronous PR-03 diagnostics run `sync_read_to_shared` and
`sync_read_to_materialized` as separate MoonBit cases. Both construct the
final owned result inside the timer. The shared case records the bytes copied
by the reader into its adopted backing; the materialized case additionally
records the observed length copied from `read_to_end`'s scratch buffer into the
caller-owned `Array`. These are structural copy counters, not inferred
allocation counts or Rust parity cases.

The PR-04 async controls similarly run `async_shared_read` and
`async_materialized_read` as separate cases. Each records the reader's observed
copy count, the number of awaited reads including EOF, and scheduler-inclusive
timing. The materialized case additionally records the observed final Core
`Bytes` length copied at the explicit `read_to_end` boundary. These controls
are structural diagnostics, not MoonBit/Rust parity cases.

The timing CSV is:

```text
implementation,name,size,batch,iterations,median_us,p95_us,bytes,copied_bytes,underlying_calls,syscalls,median_mib_per_s
```

Independent sidecars contain raw samples, copy evidence, async control evidence,
peak RSS, environment identity, and profiler output. A missing counter is
reported as unavailable or zero with an explicit scope; the benchmark never
multiplies payload size to invent an internal copy.

PR-05 removes call and syscall counters from the permanent compatibility API.
Synchronous buffered cases read underlying-call evidence from benchmark-local
probe readers and writers. Native file and TCP rows report `underlying_calls=0`
and `syscalls=0` as explicit unavailable values; they do not infer syscall
counts from iterations or payload size. Native timings remain diagnostic.

## Regression policy

The gate fails only when a comparable case is more than 15% worse than its
committed Ubuntu ratio in at least two of three batches. A noisy batch is
rerun and then fails; thresholds are not widened. Baselines may be updated only
for an explicit `name,size` allowlist backed by three structurally valid batches.

Native file, mmap, TCP, and real-disk timings remain diagnostic when no
structurally identical Rust workload exists.

The PR-02 ownership refactor refreshed only the two `buffer_shared_clone`
entries listed in `bench/baselines/pr02-candidate-cases.csv`. Attempts 1 and 2
of CI run 31325227809 each produced three structurally valid batches at a
stable ratio of approximately `0.126`. A same-toolchain, same-iteration local
A/B between the pre-PR-02 and PR-02 implementations showed unchanged
per-clone cost, so the evidence identifies a runner/toolchain ratio shift
rather than a reproducible library regression. No threshold or unrelated
baseline entry was changed.

The PR-04 implementation itself passed the complete performance job in CI run
31495616259. A documentation-only follow-up then exposed a stale
`sync_short_write_16,1024` baseline twice: run 31498034406 attempts 1 and 2
each produced three structurally valid batches at stable ratios of
approximately `2.47`, while the committed center was `2.14326`. The source
diff from the passing implementation run contained only maintenance-plan text,
and async control/copy evidence remained valid. The candidate allowlist in
`bench/baselines/pr04-candidate-cases.csv` therefore refreshes only that one
unmodified synchronous case from attempt 2; the 15% threshold and every other
baseline remain unchanged.

## Confirmed causes and limits

- Bulk copy paths use Core blit primitives; the original per-byte library loops
  were removed.
- Shared range operations use a value descriptor and have no hot-path object
  allocation in the generated native code inspected for rc.2.
- Small synchronous I/O retains trait dispatch, result construction, range
  validation, and repeated call boundaries.
- Async copy retains coroutine suspension, cancellation protection, and
  scheduler work. The current copy loop reuses `AsyncWrite::write_all` inside
  a protected chunk and flushes the destination at EOF.
- COW growth and detach capacity are tested separately from steady-state RSS.
- `perf` may be unavailable on hosted runners; Callgrind or the equivalent
  unprivileged profile is retained instead.

The library must not claim that remaining gaps are solved by changing the
baseline. Each non-parity case needs profiler evidence and a stated runtime,
compiler, adapter, or library cause.

## Verification commands

```bash
scripts/check_performance_budget .tmp/bufferutils-bench/moonbit.csv
scripts/check_performance_budget .tmp/bufferutils-bench/rust.csv
scripts/check_copy_evidence .tmp/bufferutils-bench/moonbit.csv .tmp/bufferutils-bench/moonbit-copy-evidence.csv
scripts/check_copy_evidence .tmp/bufferutils-bench/rust.csv .tmp/bufferutils-bench/rust-copy-evidence.csv
scripts/check_async_control_evidence .tmp/bufferutils-bench
scripts/check_performance_quality .tmp/bufferutils-bench/moonbit.csv .tmp/bufferutils-bench/moonbit-raw.csv
scripts/check_performance_batches bench/baselines/ubuntu-x86_64-ratios.csv .tmp/bufferutils-bench/moonbit.csv .tmp/bufferutils-bench/rust.csv
```
