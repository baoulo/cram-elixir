---
title: "CRAM Containers, Slices, Blocks and Data Series"
abstract: "A CRAM file is not a flat list of reads. Containers hold blocks, blocks form slices, and slices store data series."
stage: 1
status: draft
date: 2026-11-30
keywords: [container, slice, block, itf8]
prerequisites: ["01-why-cram.md"]
reading_time: "15 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
---

# CRAM Containers, Slices, Blocks and Data Series

## The problem

Random access and streaming both need a boundary smaller than the whole file and larger than one read. CRAM's answer is the container. Inside it, a slice is one stretch of records that share a compression header.

## On disk

Container header (§7), little-endian int32 `length`, then ITF-8 reference id, start, span, record count, LTF-8 record counter and base count, ITF-8 block count, ITF-8 landmarks, CRC32. `length` counts the bytes after that header.

Each block (§8): method byte, content-type byte, ITF-8 content id, compressed size, raw size, payload, CRC32. Content types include `FILE_HEADER` (0), `COMPRESSION_HEADER` (1), `SLICE_HEADER` (2), `EXTERNAL_DATA` (4), and `CORE_DATA` (5).

The compression header names the codec for each data series (`BF`, `CF`, `AP`, `BA`, `QS`, and the rest of §8.4). The core block is a bit stream. External blocks are byte streams. Landmarks point at slices so an index can skip.

## Standard versus this library

`CRAM.Itf8` and `CRAM.Ltf8` read the integer fields. Container and block walking is Elixir. Codec bytes are named, not reimplemented, except gzip on the SAM header block. Record decoding is `CRAM.stream/2`, through noodles-cram.

## Runnable example

`test/fixtures/tiny.cram` is the synthetic file from `TinyCram` (242 bytes, reference name `sq0` only). Observed on Elixir 1.20.2 / OTP 28:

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

The four containers are the SAM header, two empty data containers, and the EOF container. `CRAM.containers/1` yields one container per step. A test takes the first and checks the reader has not touched the second data container.

The EOF reference id is the ITF-8 value `-1`:

```elixir
{:ok, -1, <<>>} = CRAM.Itf8.decode(<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>)
```

Record decoding is a separate call, `CRAM.stream/2`. The `mix cram.info` session above did not decode a read.

## Layout

See `tutorials/assets/03-container.txt`.

```
container header
  compression header block
  slice header | core | external*
  slice header | core | external*
```

## What can go wrong

A landmark count that does not match the slice count. A `length` that asks the reader to allocate more than the configured cap. A CRC that does not match `:erlang.crc32` of the preceding header bytes. Stage 1 tests those. Stage 0 tests only truncated ITF-8 prefixes.

## Exercise

Placeholder: decode the EOF container's reference id and show it is `-1`, using `CRAM.Itf8` on `<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>`.

That last step is already possible:

```elixir
{:ok, -1, <<>>} = CRAM.Itf8.decode(<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>)
```

## Links

- CRAMv3 §2.3, §7, §8, §9
- `CRAM.Itf8`, `CRAM.Ltf8`
