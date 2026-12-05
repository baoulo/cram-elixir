---
title: "CRAM: Why Genome Alignments Need More Than gzip"
abstract: "BAM already compresses alignments with BGZF. CRAM stores differences from a reference instead, which changes both size and the trust boundary around that reference."
stage: 5
status: draft
date: 2026-11-30
keywords: [cram, bam, compression, reference]
prerequisites: []
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
---

# CRAM: Why Genome Alignments Need More Than gzip

## The problem

A sequencer emits reads. An aligner places those reads on a reference genome and writes a SAM file: one line per read, with flags, a CIGAR string, the bases, and quality scores. SAM is text. BAM is the same records in BGZF, a blocked gzip. BGZF compresses whatever bytes it is given. It does not know that most aligned bases already appear in the reference.

CRAM (Compressed Reference-oriented Alignment Map) is a different container. Where a read matches the reference, a CRAM writer can store a substitution code or nothing, instead of the base. The file is then only as useful as the reference it was built against.

## On disk, briefly

A CRAM 3 file starts with the four bytes `CRAM`, a major and minor version, and a 20-byte file id (CRAMv3 §6, printing `07a4382`). After that come containers. The first container holds a SAM header. Later containers hold slices of records. A fixed 38-byte EOF container marks a complete stream (§9).

CRAM 1.0 (2012) and 2.0 (2013) worked this idea out in Java and then in C. CRAM 2.1 added an end marker. CRAM 3.0 added checksums and rANS. CRAM 3.1 (specified for general use in 2023) kept the 3.0 layout and added codecs. That history is §15.2 of the v3 specification, not a claim about this library.

## Standard versus this library

The specification requires a reader that wants full bases to apply the reference when the preservation map says the reference is required. This library inspects 3.0 and 3.1 containers in Elixir and decodes records through pinned noodles-cram. It does not write CRAM, and it does not decode CRAM 2.1.

## Runnable example

`test/fixtures/tiny.cram` is synthetic. Its first six bytes are `<<"CRAM", 3, 0>>`. Observed with `mix cram.info` on 2026-11-30:

```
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

```elixir
{:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
{:ok, info} = CRAM.info(handle)
{3, 0} = info.version
true = info.eof
:ok = CRAM.close(handle)
```

## Layout

See `tutorials/assets/01-file.txt`.

```
CRAM | major | minor | file id (20) | header container | data containers | EOF
```

## What can go wrong

A file can be valid gzip and still be unreadable as CRAM if the reference it names is missing or has a different MD5. Truncation before the EOF container is an error in both strict and permissive mode (`reason: :truncated`). CRAM 2.1 is reported, then `CRAM.read/2` returns `reason: :unsupported_version`.

## Exercise

Open `test/fixtures/tiny.cram`, print `info.version` and `info.eof`, and close the handle. Do not print a sequence.

## Links

- CRAMv3 §1, §5, §6, §9, §15.2: https://samtools.github.io/hts-specs/CRAMv3.pdf
- `CRAM.open/2`, `CRAM.info/1`, `CRAM.Itf8`, `CRAM.Ltf8`
