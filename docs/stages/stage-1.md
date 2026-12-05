# Stage 1 — header and container inspector

Status: completed for the Stage 1 gate. This is not a record decoder.

## What landed

- `CRAM.open/2`, `close/1`, `info/1`, `header/1`, `metadata/1`, `containers/1`, `export_context/1`
- `mix cram.info`
- CRAM 3.0 and 3.1 file definition, container headers, block headers, container and block CRC32, EOF recognition
- SAM header text from a raw or gzip `FILE_HEADER` block, including `@HD`, `@SQ`, `@RG`, `@PG`
- Caps on container bytes, block sizes, block count, landmark count, and inflated header size
- CRAM 2.1 is identified and not walked (`reason: :unsupported_version`)
- `CRAM.stream/2` returns `reason: :unsupported_codec`
- `CRAM.write/3` returns `reason: :unsupported`

CRC interpretation was checked against the published 38-byte EOF container. `:erlang.crc32` of the header bytes before the CRC field is `1339669765`. The block CRC is `1258382318`. Both match CRAMv3 §9.

## Tests executed

```
mix format
mix credo --strict
mix test --cover
mix cram.info test/fixtures/tiny.cram
mix run examples/gnosis_context.exs test/fixtures/tiny.cram
```

Results on this machine (macOS arm64, Elixir 1.20.2, OTP 28.3.1):

- Formatter: clean.
- Credo strict: no issues.
- ExUnit: 43 passed (7 doctests, 3 properties, 33 tests).
- Coverage: total 81.87%. `CRAM.Reader` 81.29%. Uncovered lines are mostly unused error branches (negative container length, gzip inflate failure, short block payload). The oversized-block and oversized-landmark tests do hit `reason: :allocation_limit`.
- `containers/1` halted after the first container did not read past `header_end`, which is before the second data container.
- samtools 1.25 / htslib 1.25: **run**, passed. Commands: `samtools view -C -T ref.fa -o out.cram in.sam` and `samtools view -H out.cram`. The stored header matched `view -H` after removing the `@PG` line that `view -H` appends. The temporary file was CRAM 3.1.
- Benchmark harness: **not run** this stage. Stage 0 still records `baselines_unmeasured`. No throughput number is claimed.
- Dialyzer: **not run**.
- GitHub Actions on ubuntu-latest and macos-14: **not run**.

## Exclusions

- Data-series codecs, slice reconstruction, and reference fetching are not implemented.
- Block methods other than raw, and gzip on the SAM header, are named and left compressed.
- CRAI and region queries are Stage 4.
- Writing stays unsupported.

## Next stage

Stage 2 can trust `@SQ` `M5` strings from `CRAM.header/1` and must not log the sequence it checks.
