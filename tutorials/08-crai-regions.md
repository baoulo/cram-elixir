---
title: "CRAI and Indexed Genomic Region Access"
abstract: "A CRAI file is a small text index beside the CRAM file. Region queries are only as trustworthy as the coordinate convention and the reference cache."
stage: 4
status: draft
date: 2026-11-30
keywords: [crai, index, region]
prerequisites: ["07-streaming-alignments.md"]
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://www.htslib.org/
---

# CRAI and Indexed Genomic Region Access

## The problem

Scanning every container to answer "reads on sq0 from 1 to 4" reads slices that cannot overlap that interval. CRAI records, for each slice, the sequence id, start, span, and the file offsets a reader needs. The text format is an interoperability convention used by samtools. It is not the container header.

## On disk

Six columns, one slice per line: sequence id, start, span, container offset, slice offset, slice size. samtools 1.25 wrote this for `test/fixtures/regions/sample.cram.crai`:

```
0	1	8	370	196	125
-1	0	0	709	187	80
```

Start `1` is the SAM 1-based position of the slice. Start `0` means the row has no position. Sequence id `-1` is the unmapped bin. Region strings are 1-based and inclusive, the same interval `samtools view` uses. Decoded `%CRAM.Alignment` positions stay 1-based.

## Standard versus this library

`CRAM.Crai` is pure Elixir. It rejects non-integers (`reason: :bad_header`) and lines longer than 4096 bytes (`reason: :allocation_limit`). A missing index is `reason: :index_missing`. Region reads go through the same NIF and the same reference provider as a full scan. noodles `Reader::query` and `query_unmapped` select the records. `CRAM.write/3` stays `{:error, %CRAM.Error{reason: :unsupported}}`.

## Runnable example

This session was run on 2026-11-30 against the synthetic reference-free fixture:

```elixir
{:ok, handle} = CRAM.open("test/fixtures/regions/sample.cram")
{:ok, left} = CRAM.read(handle, region: "sq0:1-4")
{:ok, right} = CRAM.read(handle, region: "sq0:5-8")
{:ok, none} = CRAM.read(handle, region: "sq0:9-9")
{:ok, unmapped} = CRAM.read(handle, region: :unmapped)
["read1"] = Enum.map(left, & &1.qname)
["read3"] = Enum.map(right, & &1.qname)
[] = none
["read2"] = Enum.map(unmapped, & &1.qname)
:ok = CRAM.close(handle)
{:error, %CRAM.Error{reason: :unsupported}} = CRAM.write("out.cram", <<>>)
```

```
sq0:1-4: ["read1"]
sq0:5-8: ["read3"]
sq0:9-9: []
unmapped: [{"read2", 4}]
```

`CRAM.write("out.cram", <<>>)` returned `reason: :unsupported`.

## Layout

See `tutorials/assets/08-crai.txt`.

```
file.cram.crai
  seqid  start  span  container_offset  slice_offset  slice_size
  0      1      8     ...               ...           ...
  -1     0      0     ...               ...           ...
```

## What can go wrong

An index for a different file still parses and then returns the wrong reads. A half-open interval is not what this library or samtools uses: `sq0:1-4` includes both ends. A binary source has no sibling path, so pass `:index`. A missing `.crai` is `reason: :index_missing`, not an empty list.

## Exercise

Parse `test/fixtures/regions/sample.cram.crai`, query `sq0:1-4`, `sq0:9-9`, and `:unmapped`, and compare the qnames with `samtools view` on the same file.

## Links

- `CRAM.Crai`
- `CRAM.read/2` with `:region`
- `docs/specification-notes.md` coordinate section
