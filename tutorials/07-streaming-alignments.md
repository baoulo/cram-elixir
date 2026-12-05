---
title: "Streaming CRAM Alignments Through the BEAM"
abstract: "Record decoding is the expensive part. It should arrive in bounded batches, stop when the stream stops, and return a SAM-shaped struct."
stage: 3
status: draft
date: 2026-11-30
keywords: [stream, rustler, alignment, cancellation]
prerequisites: ["05-inspecting-files.md", "06-reference-provider.md"]
reading_time: "14 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://github.com/zaeleus/noodles
---

# Streaming CRAM Alignments Through the BEAM

## The problem

A BEAM process that decodes an entire CRAM file inside one NIF call cannot be cancelled, and it copies every record onto the heap before the caller can drop it. Dirty schedulers do not fix that. The call has to be bounded.

## On disk

Decoding means: read the compression header, inflate blocks with the declared method, walk data series, apply read features to the reference when the slice requires it, and emit SAM fields. Codecs are specified in CRAMv3 §13 and in CRAMcodecs. This library does not reimplement them. noodles-cram 0.103.0 does, and the API upstream still calls experimental.

## Standard versus this library

Elixir resolves references first and passes `{name, md5, sequence}` into the NIF. The NIF builds an in-memory FASTA repository and does not open a socket. Each call returns at most `:batch_size` records (default 256) plus a continuation held in a resource. Halting the stream calls `cancel/1`, which sets a flag checked between records inside a batch. `%CRAM.Alignment` positions are SAM 1-based. A missing position, sequence, or quality is `nil` (SAM text `0` or `*`). Unknown tags are kept. Hex tags are decoded bytes, `{:hex, binary}`, not the hex text. Writing is still unsupported.

If the shared library does not load, `CRAM.info/1` still works and decode returns `reason: :native_unavailable`.

## Runnable example

`test/fixtures/decode/no_ref.cram` keeps its bases in the file. This session was run on 2026-11-30:

```elixir
{:ok, handle} = CRAM.open("test/fixtures/decode/no_ref.cram")
{:ok, [first | _]} = CRAM.read(handle, limit: 1)
"read1" = first.qname
:ok = CRAM.close(handle)
```

```
%CRAM.Alignment{
  qname: "read1",
  flag: 0,
  rname: "sq0",
  pos: 1,
  mapq: 60,
  cigar: "8M",
  rnext: "*",
  pnext: nil,
  tlen: 0,
  seq: "TTCACCCA",
  qual: "IIIIIIII",
  tags: [{"RG", "g1"}]
}
```

samtools 1.25 prints the same read as:

```
read1	0	sq0	1	60	8M	*	0	0	TTCACCCA	IIIIIIII	RG:Z:g1
```

`nil` for `pnext` is SAM column `0`. Opening `needs_ref.cram` with no provider returns:

```
%{reason: :reference_missing, detail: "reference sequence was not available to the decoder"}
```

That error does not contain the bases. Passing `CRAM.Reference.Local` for `test/fixtures/decode/ref.fa` reconstructs `TTCACCCA`.

## Layout

See `tutorials/assets/07-stream.txt`.

```
Elixir stream
  -> resolve references (or pass none)
  -> NIF batch (dirty CPU, capped)
  -> %CRAM.Alignment{}
  -> halt sets the cancellation flag and does not request the next batch
```

## What can go wrong

A missing reference. A container the pinned crate cannot decode: `CRAM.read/2` returns `%CRAM.Error{}` and a later `CRAM.info/1` on a healthy file still works. `samtools view -T` may add `MD` and `NM` tags that were not stored in the CRAM; the differential test ignores those two. Unmapped reads are stored with mapping quality 0, which this decoder returns as `0` rather than `nil`.

## Exercise

`Enum.take` the stream of `test/fixtures/decode/no_ref.cram` with `batch_size: 1` and confirm the only yielded name is `read1`. Then `CRAM.read/2` the same handle's path again and confirm both reads are still there. Halting one stream does not damage the file.

## Links

- `CRAM.stream/2`, `CRAM.read/2`, `CRAM.Alignment`, `native/cram_nif`
- noodles-cram 0.103.0
- CRAMv3 §8 and §10
