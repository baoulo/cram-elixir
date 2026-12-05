# Stage 2 — reference resolver

Status: completed for the Stage 2 gate. Inspection still does not decode records, and it does not fetch bases.

## What landed

- `CRAM.ReferenceProvider.fetch/3`
- `CRAM.Reference.Local` reads a caller FASTA, uses a sibling `.fai` when the name is present, normalizes with the SAM MD5 rule, and checks `M5` before returning bases
- `CRAM.Reference.Cache` stores an accepted sequence under a caller-chosen directory, named by the 32-digit checksum, and hashes the file again on a hit
- `CRAM.Reference.Refget` speaks `GET {base}/sequence/{md5}` only when `allow_network: true`. The default is false. `CRAM.open/2` does not construct it
- Raw slice headers record `external_reference`. Embedded ids and an all-zero MD5 do not fetch. Gzip slice headers are not inflated
- Missing, empty, and mismatched references return `reason: :reference_missing` or `:reference_checksum_mismatch` with the name and checksum only

`CRAM.open/2` stores `:reference` on the handle. `CRAM.info/1` and `CRAM.containers/1` do not call it. A counting provider stayed at zero calls while those functions ran.

## Tests executed

```
mix format
mix credo --strict
mix test
mix test --cover
```

Results on this machine (macOS arm64, Elixir 1.20.2, OTP 28.3.1):

- Formatter: clean.
- Credo strict: no issues.
- ExUnit: 55 passed (7 doctests, 3 properties, 45 tests). The Stage 1 `:samtools` header comparison is still in that count and passed. No new samtools command was added.
- Coverage: total 82.65%. New modules: `CRAM.Reference.Local` 87.14%, `CRAM.Reference.Cache` 76.19%, `CRAM.Reference.Refget` 88.89%, `CRAM.Reference.MD5` 100%, `CRAM.SliceHeader` 78.57%, `CRAM.Reference` 25% (the non-struct clause is untested). This is a coverage report, not a conformance claim.
- Refget tests used a local `:gen_tcp` stub on `127.0.0.1`. A provider with `allow_network: false` returned `reason: :network_disabled` against port 9 without connecting.
- Tutorial 06 transcript was captured with `mix run` against `tutorials/fixtures/sq0.fa`. The checksum-mismatch error did not contain `TTCACCCA`.
- Benchmark harness: **not run**. Still `baselines_unmeasured`.
- Dialyzer: **not run**.
- GitHub Actions on ubuntu-latest and macos-14: **not run**.

## Exclusions

- Record decoding does not call the provider yet.
- Gzip slice headers are named and left compressed.
- Optional slice-header tags after the MD5 are not decoded.
- Writing stays unsupported.

## Next stage

Stage 3 can pass already-resolved `{name, md5, sequence}` tuples into the noodles-cram NIF. The NIF must not open a socket.
