---
title: "Losslessness, Codecs, Compatibility and the Limits of a CRAM Reader"
abstract: "A CRAM file can be lossless. A particular writer setting, codec, or library pin may not be. This article lists what v0.1 actually does."
stage: 5
status: draft
date: 2026-11-30
keywords: [codecs, lossless, compatibility]
prerequisites: ["02-bam-versus-cram.md", "07-streaming-alignments.md", "08-crai-regions.md"]
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://samtools.github.io/hts-specs/CRAMcodecs.pdf
---

# Losslessness, Codecs, Compatibility and the Limits of a CRAM Reader

## The problem

"Supports CRAM" is an easy sentence and a hard test matrix. Version 3.1 adds compression methods. Deprecated Golomb codecs are still in the text. A preservation map can drop quality scores on purpose. A reader that silently invents those scores is wrong. A reader that claims conformance because one synthetic file matched `samtools view` is also wrong.

## On disk

Methods 0–4 exist in 3.0 (raw, gzip, bzip2, lzma, rANS 4x8). Methods 5–8 are 3.1 (rANS 4x16, adaptive arithmetic, fqzcomp, name tokeniser), specified in CRAMcodecs (`563e8ab`). Data-series codec ids are CRAMv3 §3: NULL through GAMMA, including deprecated Golomb and Golomb-Rice.

The synthetic decode fixtures use raw, gzip, and rans4x16. The other methods are delegated and not separately tested.

## Standard versus this library

v0.1 delegates record decoding to noodles-cram 0.103.0 and says so in `docs/compatibility.md`. It does not reimplement those codecs in Elixir. Inspecting containers, the SAM header, CRAI text, and reference checksums is Elixir. CRAM 2.1 decode is unsupported. Writing is unsupported. Network reference fetch is off unless `allow_network: true`.

A measured run of the two-record fixture is in `docs/benchmarks/stage-5.md`. This article does not repeat a throughput number. If that file says **not run**, no number from this series is a measurement.

## Runnable example

A 40-byte prefix of `test/fixtures/tiny.cram` and a 26-byte CRAM 2.1 definition were opened on 2026-11-30.

```elixir
{:ok, short} = CRAM.open({:binary, binary_part(File.read!("test/fixtures/tiny.cram"), 0, 40)})
{:error, truncated} = CRAM.info(short)
:truncated = truncated.reason
:ok = CRAM.close(short)

definition = <<"CRAM", 2, 1>> <> :binary.copy("x", 20)
{:ok, legacy} = CRAM.open({:binary, definition})
{:error, blocked} = CRAM.read(legacy)
:unsupported_version = blocked.reason
:ok = CRAM.close(legacy)
{:error, %CRAM.Error{reason: :unsupported}} = CRAM.write("out.cram", <<>>)
```

The truncated error's offset was 40. The version error's detail was `only CRAM 3.0 and 3.1 records are decoded`. `CRAM.write/3` did not create a file.

## Layout

See `tutorials/assets/09-limits.txt`.

```
works: inspect 3.0/3.1, decode via pinned noodles, region query
does not: write, CRAM 2.1 decode, implicit network, Elixir codecs
```

## What can go wrong

Equating a lossless codec with a lossless file. Trusting a quality score or a tag the writer never stored. Publishing a throughput figure that is not in `docs/benchmarks/` with the hardware and tool versions. Calling the samtools comparison on one synthetic file a conformance test.

## Exercise

Read `docs/compatibility.md` and name one delegated capability (record decode) and one unsupported capability (write, or CRAM 2.1 decode).

## Links

- `docs/compatibility.md`, `docs/spec-coverage.md`, `docs/benchmarks/stage-5.md`
- CRAMv3 §3, §8, §14, §15.2: https://samtools.github.io/hts-specs/CRAMv3.pdf
- CRAMcodecs: https://samtools.github.io/hts-specs/CRAMcodecs.pdf
- `CRAM.write/3`, `CRAM.read/2`
