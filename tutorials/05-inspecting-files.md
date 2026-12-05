---
title: "Inspecting CRAM Files with Elixir"
abstract: "Header and container metadata can be read without reconstructing alignments. That is a separate milestone from a full decoder."
stage: 1
status: draft
date: 2026-11-30
keywords: [inspector, header, mix]
prerequisites: ["03-containers-slices-blocks.md"]
reading_time: "10 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
---

# Inspecting CRAM Files with Elixir

## The problem

A pipeline often needs the reference names, the CRAM version, and whether the file is truncated, without paying for a full decode. `samtools view -H` already does the header half. An Elixir inspector should do that and stop at container boundaries.

## On disk

See article 3. The inspector reads the file definition, the header container, and each following container header and block header. It gunzips only the SAM header block. It does not interpret data series.

## Standard versus this library

```elixir
{:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
{:ok, info} = CRAM.info(handle)
{:ok, header} = CRAM.header(handle)
"sq0" = hd(header.sequences).name
:ok = CRAM.close(handle)
true = info.eof
```

Strict mode fails on a bad container CRC, a truncated file, or an unknown block method. Permissive mode still refuses truncated input and oversized declarations. It records an unknown block method on the container and continues. Neither mode repairs bytes. Sizes above `:max_block_bytes` or `:max_landmarks` return `reason: :allocation_limit` before that buffer is allocated.

## Runnable example

```
$ mix cram.info test/fixtures/tiny.cram
path: test/fixtures/tiny.cram
CRAM 3.0
file_id: cram-elixir-fixture!
bytes: 242
supported: true
containers: 4
eof: true
block_methods: raw
references:
  sq0	LN:8	M5:be19336b7e15968f7ac7dc82493d9cd8
```

What the parser did: it read 26 definition bytes, checked each container CRC with `:erlang.crc32` of the header bytes that precede the CRC field, named the raw blocks, and gunzipped nothing because the SAM header block was raw. The `M5` string is copied from `@SQ`. The bases that hash to it are not in the output.

`examples/gnosis_context.exs` calls `CRAM.export_context/1` and prints the same names, lengths, and MD5 strings. It does not depend on Gnosis.

Against samtools 1.25, `samtools view -C -T ref.fa -o out.cram in.sam` then `samtools view -H` matched the stored header on a synthetic one-read file, after dropping the `@PG` line `view -H` appends. That comparison is `CRAM.InspectorTest`. It is not a conformance certificate.

## Layout

See `tutorials/assets/05-inspect.txt`.

```
mix cram.info path
  version, file id, @SQ names and lengths and M5, container count, block methods
```

## What can go wrong

Asking the inspector to "just decode a few reads". That is Stage 3 and needs a reference policy. A truncated header CRC. A declared uncompressed size above `max_block_bytes`.

## Exercise

Run `mix cram.info` on `test/fixtures/tiny.cram`. Then open a 40-byte prefix of that file and confirm `CRAM.info/1` returns `reason: :truncated`.

## Links

- `CRAM.open/2`, `CRAM.info/1`, `CRAM.header/1`, `CRAM.containers/1`, `mix cram.info`
- `docs/compatibility.md`
- CRAMv3 §6 and §7: https://samtools.github.io/hts-specs/CRAMv3.pdf
