# Stage 0 — format revisions and codec strategy

Status: completed for the Stage 0 gate. This is not a CRAM reader.

## Decisions

- Inspect and, later, decode CRAM 3.0 and 3.1. CRAM 2.1 will be detected and refused for decode.
- Pure Elixir owns ITF-8, LTF-8, and (from Stage 1) containers, headers, CRAI text, and reference checksums.
- Record decoding will use a Rustler NIF around noodles-cram 0.103.0 (MIT, 2026-11-20), pinned. Not compiled in this stage.
- samtools / HTSlib 1.25 is an external oracle, not a linked library. Local binary: `/opt/homebrew/bin/samtools`, samtools 1.25, htslib 1.25.
- Writing stays unsupported through v0.1.
- Reference retrieval will default to offline.
- Hex name `cram` returned 404 on 2026-11-30. Not reserved, not published.
- Toolchain pin is Elixir 1.20.2 / OTP 28.3.1 because OTP 29.0.4 is not installed. CI workflow requests Elixir 1.20.2 and OTP 28.3. That workflow was **not run**.

Normative printing: CRAMv3 `07a4382` (4 Jun 2025). No hts-specs change for the CRAM text after the prompt date 2026-11-02. Details are in `docs/specification-notes.md`.

## Tests executed

```
mix format
mix credo --strict
mix test --cover
mix run bench/run.exs
```

Results on this machine (macOS arm64, Elixir 1.20.2, OTP 28.3.1):

- Formatter: clean.
- Credo strict: no issues (11 source files).
- ExUnit: 33 passed (7 doctests, 3 properties, 23 tests).
- Coverage: total 96.52%. `CRAM`, `CRAM.Error`, `CRAM.Itf8`, `CRAM.Ltf8`, `Inspect.CRAM.Source` at 100%. `CRAM.Source` at 89.19%. The missed Source clauses are the file-position failure and short `pread` / `:eof` / posix branches, which this stage does not simulate.
- Benchmark harness printed `status: baselines_unmeasured`. No throughput or memory number is claimed.
- samtools comparisons: **not run**. This stage has no fixture that samtools must read.
- Dialyzer: **not run**. The CI job is `continue-on-error: true` and was not executed here.
- GitHub Actions on ubuntu-latest and macos-14: **not run**.

## Exclusions

- `CRAM.open/2`, containers, SAM headers, references, records, CRAI, and `write/3` are unimplemented. The compatibility matrix says so.
- ITF-8 five-byte decode masks unused high bits in the last nibble, matching the spec sentence and HTSlib. It does not error on those bits.
- Container CRC span and CRAI coordinate base are documented as unresolved until Stage 1 and Stage 4.

## Next stage

Stage 1 can parse a file definition and container headers with `CRAM.Itf8` and `CRAM.Ltf8`, and it must check the published 38-byte EOF container before trusting the CRC interpretation.
