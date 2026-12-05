# Stage 4 — CRAI and region reads

Status: completed for the Stage 4 gate. `CRAM.write/3` is still unsupported.

## What landed

- `CRAM.Crai` parses the six-column index. Gzip and plain text are both accepted. Non-integers are `reason: :bad_header`. A line over 4096 bytes, or text over 16 MiB, is `reason: :allocation_limit`. A missing file is `reason: :index_missing`.
- Sequence id `-1` is stored as `nil`. Alignment start is kept as written. samtools 1.25 wrote `1` for a slice whose records start at SAM position 1, and `0` for the unmapped bin. That comparison is in `docs/specification-notes.md` and was recorded before the membership assertions.
- `CRAM.read/2` and `CRAM.stream/2` accept `:region` (`"sq0:1-4"` or `:unmapped`). The default index is `path.cram.crai`. The NIF opens a seekable reader, builds the same in-memory reference repository, and calls noodles `Reader::query` or `query_unmapped`.
- `CRAM.write/3` still returns `reason: :unsupported`.

## Tests executed

```
mix format
mix credo --strict
mix test
mix test --cover
```

samtools 1.25 / htslib 1.25. The region fixture was produced with:

```
samtools view -C --output-fmt-option no_ref -o test/fixtures/regions/sample.cram test/fixtures/regions/in.sam
samtools index test/fixtures/regions/sample.cram
```

The membership test compared `CRAM.read/2` with:

```
samtools view test/fixtures/regions/sample.cram sq0:1-4
samtools view test/fixtures/regions/sample.cram sq0:5-8
samtools view test/fixtures/regions/sample.cram sq0:2-3
samtools view test/fixtures/regions/sample.cram sq0:9-9
samtools view test/fixtures/regions/sample.cram '*'
```

Observed qnames: `sq0:1-4` → `read1`, `sq0:5-8` → `read3`, `sq0:2-3` → `read1`, `sq0:9-9` → none, unmapped → `read2`.

Results on this machine (macOS arm64, Elixir 1.20.2, OTP 28.3.1, Rust 1.97.1):

- Formatter: clean.
- Credo strict: no issues.
- ExUnit: 64 passed (7 doctests, 3 properties, 54 tests). The `:samtools` cases ran.
- Coverage: total 82.10%. `CRAM.Crai` 85.71%. `CRAM.Decode` 78.31%. This is a coverage report, not a conformance claim.
- Benchmark harness: **not run**.
- Dialyzer: **not run**.
- GitHub Actions on ubuntu-latest and macos-14: **not run**.

## Exclusions

- Writing stays unsupported.
- bzip2, lzma, rANS 4x8, adaptive arithmetic, fqzcomp, and the name tokeniser remain delegated and not separately tested.
- The region fixture is reference-free, so the query did not need a provider. A region on a file that needs a reference still goes through the Stage 2 resolver.

## Next stage

Stage 5 adds mutation fuzzing, a measured benchmark on the synthetic fixture, the editorial pass on tutorials 01–09, and the release checklist.
