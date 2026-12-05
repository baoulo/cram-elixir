# Stage 5 — robustness, benchmarks, tutorials

Status: completed for the Stage 5 gate. Writing is still unsupported. The package was not published.

## What landed

- `CRAM.FuzzTest` mutates container length, the trailing CRC word, ITF-8-sized `0xFF` runs, single bytes, and truncation of `tiny.cram` and `no_ref.cram`. A crash would be written under `test/fixtures/corpus/`. This run did not write one.
- Declared uncompressed size `2_000_000_000` still returns `reason: :allocation_limit` before that buffer is allocated. CRAM 2.1 `CRAM.read/2` returns `reason: :unsupported_version`. An unknown reference name returns `reason: :reference_missing`. A bad checksum returns `reason: :reference_checksum_mismatch`. Neither error string contains `TTCACCCA`.
- `mix run bench/run.exs` measured the 1116-byte, 2-record fixture. The printed table is `docs/benchmarks/stage-5.md`.
- Tutorials 01–09 are drafts. Each names an ASCII layout under `tutorials/assets/`. `mix cram.tutorials` parses and runs the Elixir fences.
- `docs/release-checklist.md` checks only the acceptance items this run executed.
- `CRAM.write/3` is still `reason: :unsupported`.

## Tests executed

```
mix format --check-formatted
mix credo --strict
mix test
mix test --cover
mix run bench/run.exs
```

`mix test` includes the doctests and `mix cram.tutorials` via `CRAM.TutorialsTest`.

Results on this machine (macOS arm64, Apple M1 Max, Elixir 1.20.2, OTP 28.3.1, Rust 1.97.1, noodles-cram 0.103.0, samtools 1.25):

- Formatter: clean.
- Credo strict: no issues.
- ExUnit: 70 passed (7 doctests, 5 properties, 58 tests). The `:samtools` cases ran. The tutorial task printed `checked 9 tutorial drafts`.
- Coverage: total 83.55%. `Mix.Tasks.Cram.Tutorials` 80.00%. `CRAM.Decode` 81.93%. This is a coverage report, not a conformance claim.
- Benchmark: measured. See `docs/benchmarks/stage-5.md`. Benchee printed read at 1.13 K ips (median 0.85 ms, 25.85 KB) and info at 0.51 K ips (median 1.06 ms, 92.54 KB). The info average deviation was ±328.05%.
- Fuzz corpus: no crash file. `test/fixtures/corpus/README.md` only.
- Dialyzer: **not run**.
- GitHub Actions on ubuntu-latest and macos-14: **not run**.

## Exclusions

- Writing stays unsupported, so there is no write round trip.
- bzip2, lzma, rANS 4x8, adaptive arithmetic, fqzcomp, and the name tokeniser stay delegated and not separately tested.
- The benchmark file has two records. It does not say how the reader behaves on a large CRAM file.
- Tutorial review boxes in `tutorials/series-introduction.md` are for a person. They were not checked by this run.

## Capabilities that work

Inspect CRAM 3.0 and 3.1. Resolve an offline reference. Decode records through the pinned NIF. Query a region from a `.crai` file.

## Capabilities that do not

Write CRAM. Decode CRAM 2.1. Fetch a reference from the network unless the caller passes `allow_network: true`.
