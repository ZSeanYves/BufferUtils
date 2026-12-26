# BufferUtils Documentation

BufferUtils is a pre-1.0 MoonBit library for shared immutable byte ranges,
copy-on-write mutable buffers, and composable synchronous and asynchronous
streaming I/O.

The current source version is `0.40.0-rc.3`. The repository does not publish
packages, create tags, or create GitHub Releases automatically.

## Reading order

Start with the [rc.3 audit](RC3.md) for local results, adoption limits and
outstanding release checks. The [rc.2 audit](AUDIT_2026-12-26.md) records
the earlier baseline.

1. [Architecture and contracts](ARCHITECTURE.md) explains package boundaries,
   ownership semantics, copy boundaries, I/O behavior, native safety, naming,
   and deliberate exclusions.
2. [Maintenance plan](MAINTENANCE_PLAN_0.40.md) records the current state and
   the staged PR plan for reaching final release quality.
3. [Performance evidence](PERFORMANCE.md) defines the benchmark method, the
   latest verified CI results, known causes, and the remaining limits.
4. [Migration guide](MIGRATION.md) covers 0.37 through 0.40.0-rc.3.
5. [Release procedure](RELEASE.md) is the maintainer-only checklist for RC,
   consumer verification, and manual publication.
6. [PR-05 public API review](API_REVIEW_PR05.md) records every intentional
   surface removal, migration rule, and rollback condition in the governance
   change.

## Sources of truth

- Generated `pkg.generated.mbti` files are the machine-checked public API.
- `API_ALLOWLIST.txt` is the exact reviewed surface, while `API_EVIDENCE.tsv`
  maps every public API owner to focused tests or executable examples.
- `moon.mod` is the module and version source of truth.
- CI uses the latest MoonBit toolchain available at run time and records its
  identity in every validation and performance artifact.
- The Rust comparison uses the toolchain and locked dependencies in
  [bench/rust-reference](../bench/rust-reference/).
- Executable tests, sanitizer jobs, coverage reports, and performance
  artifacts take precedence over prose claims.

## Repository layout

- `src/buffer`, `src/io`, `src/async_io`, and `src/native` are the four
  maintained functional packages.
- `src/examples` contains executable documentation and is not a compatibility
  package.
- `src/bench` and `src/bench_async` contain MoonBit benchmark entry points.
- `bench/` retains the Rust reference project and committed benchmark data.
- `docs/` and `scripts/` contain documentation and verification tooling. The
  Rust reference lock is kept with `bench/rust-reference`; there are no
  maintained functional packages at the repository root.

The `src` source root is an implementation-layout detail. It does not add
`src` to public package import paths.

Coverage reports may include zero-execution benchmark rows because benchmark
entry points share the source root. The coverage gate intentionally aggregates
only the four core package reports (`buffer`, `io`, `async_io`, and `native`).

## Documentation policy

Every public symbol needs a generated interface entry, API documentation, and
either a focused test or an executable example. A performance statement must
link to a reproducible CI artifact and must state whether it is a regression
gate, a parity result, or diagnostic evidence. Historical migration details
remain in `MIGRATION.md` and must not be copied into current API claims.
