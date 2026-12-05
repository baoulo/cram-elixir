# Stage 3 — slice and alignment decode

Status: completed for the Stage 3 gate. Writing is still unsupported.

## What landed

- `native/cram_nif` is a Rustler 0.38 NIF. `Cargo.lock` pins noodles-cram 0.103.0, noodles-fasta 0.69.0, and noodles-sam 0.94.0. The dirty CPU scheduler runs `next_batch`.
- Elixir resolves `{name, md5, sequence}` and passes them in. The NIF builds a `noodles_fasta::Repository` in memory. It does not open a socket and it does not read a FASTA path of its own.
- Each call returns at most `:batch_size` records (default 256). The stream resource is the continuation. Halting calls `cancel/1`, and the NIF checks that flag between records inside a batch.
- `%CRAM.Alignment` uses SAM field names. `pos` is 1-based when present. Missing sequence and quality are `nil`. Hex tags are `{:hex, decoded_bytes}`.
- If `priv/native/cram_nif.so` cannot be loaded, the Elixir stubs stay in place. Inspection does not call them. Decode returns `reason: :native_unavailable`.
- A container the crate cannot decode, including a panic inside noodles for a missing reference, becomes `%CRAM.Error{}`. The VM stays up. `CRAM.write/3` is still `reason: :unsupported`.

## Tests executed

```
mix format
mix credo --strict
mix test
mix test --cover
mix cram.info test/fixtures/decode/no_ref.cram
mix cram.info test/fixtures/decode/needs_ref.cram
```

samtools 1.25 / htslib 1.25. The fixtures were produced with:

```
samtools view -C -T test/fixtures/decode/ref.fa -o test/fixtures/decode/needs_ref.cram test/fixtures/decode/in.sam
samtools view -C --output-fmt-option no_ref -o test/fixtures/decode/no_ref.cram test/fixtures/decode/in.sam
```

The differential test compared `CRAM.read/2` with:

```
samtools view -T test/fixtures/decode/ref.fa test/fixtures/decode/needs_ref.cram
samtools view test/fixtures/decode/no_ref.cram
```

`samtools view -T` adds `MD` and `NM`. The test ignores those two tags. Core SAM columns matched, including the reference-backed sequence `TTCACCCA` and the unmapped read `read2`.

Results on this machine (macOS arm64, Elixir 1.20.2, OTP 28.3.1, Rust 1.97.1):

- Formatter: clean.
- Credo strict: no issues.
- ExUnit: 61 passed (7 doctests, 3 properties, 51 tests). The `:samtools` cases ran.
- Coverage: total 82.13%. `CRAM.Decode` 78.33%. `CRAM.Native` 44.44% (the load-failure stubs are not what the test process hits). This is a coverage report, not a conformance claim.
- A byte flipped in `no_ref.cram` made `CRAM.read/2` return `%CRAM.Error{}`. A following `CRAM.info/1` on the intact file succeeded.
- Opening `needs_ref.cram` with no provider returned `reason: :reference_missing` and the error did not contain `TTCACCCA`.
- Benchmark harness: **not run**.
- Dialyzer: **not run**.
- GitHub Actions on ubuntu-latest and macos-14: **not run**. The workflow now installs Rust 1.97.1. That job has not been executed.

## Exclusions

- CRAI region queries are Stage 4.
- bzip2, lzma, rANS 4x8, adaptive arithmetic, fqzcomp, and the name tokeniser are delegated and not separately tested. The fixtures use raw, gzip, and rans4x16.
- Writing stays unsupported.

## Next stage

Stage 4 parses CRAI text in Elixir and calls noodles `query` / `query_unmapped` with that index. Coordinate bases are still to be confirmed against samtools before the region assertions.
