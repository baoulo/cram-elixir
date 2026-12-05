---
title: "BAM Versus CRAM: What Changes on Disk"
abstract: "BAM and CRAM can represent the same alignments. The bytes, the checksums, and the dependency on a reference do not match."
stage: 5
status: draft
date: 2026-11-30
keywords: [bam, cram, bgzf, sam]
prerequisites: ["01-why-cram.md"]
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://samtools.github.io/hts-specs/SAMv1.pdf
---

# BAM Versus CRAM: What Changes on Disk

## The problem

Tools say "BAM/CRAM" as if the formats were a compression switch. A BAM file is self-contained: BGZF blocks hold a SAM header and binary records. A CRAM file may refuse to reconstruct bases until a reference with the expected MD5 is supplied. Swapping the extension without changing that policy loses bases or reconstructs them against the wrong sequence.

## On disk

BAM: magic `BAM\1`, SAM header text, then records with a fixed binary layout (ref id, position, flags, CIGAR, sequence, qualities, tags) inside BGZF.

CRAM 3: magic `CRAM`, version, file id, then containers of independently compressed blocks. Records are split into data series (flags, positions, bases, qualities, tags) and those series are codec-encoded into a core bit block and external byte blocks (CRAMv3 §8 and §10).

Positions in the SAM/BAM record are 1-based. Decoded `%CRAM.Alignment` positions are 1-based. CRAI start `1` on the synthetic region fixture is that same position; CRAI start `0` means the row has no position. See `docs/specification-notes.md`.

## Standard versus this library

Both formats can represent a SAM record when the CRAM writer keeps every series. The specification also allows a writer to drop names, qualities, or tags (preservation map, §8.4). This library does not treat "CRAM" as a synonym for "lossless". `CRAM.write/3` returns `reason: :unsupported`. There is no BAM reader in this package.

## Runnable example

The same synthetic SAM, `test/fixtures/decode/in.sam`, was written to BAM and to reference-free CRAM on 2026-11-30 with samtools 1.25:

```
samtools view -b -o tutorials/fixtures/sample.bam test/fixtures/decode/in.sam
samtools view -C --output-fmt-option no_ref -o test/fixtures/decode/no_ref.cram test/fixtures/decode/in.sam
```

`samtools view -H tutorials/fixtures/sample.bam` begins:

```
@HD	VN:1.6	SO:unsorted
@SQ	SN:sq0	LN:8	M5:be19336b7e15968f7ac7dc82493d9cd8
@PG	ID:samtools	PN:samtools	VN:1.25	CL:samtools view -b -o tutorials/fixtures/sample.bam test/fixtures/decode/in.sam
```

`mix cram.info test/fixtures/decode/no_ref.cram` printed:

```
path: test/fixtures/decode/no_ref.cram
CRAM 3.1
file_id: test/fixtures/decode
bytes: 1116
supported: true
containers: 4
eof: true
block_methods: gzip,raw,rans4x16
references:
  sq0	LN:8	M5:be19336b7e15968f7ac7dc82493d9cd8
```

The `@SQ` name, length, and MD5 match. The containers and the block methods do not exist in the BAM header.

```elixir
{:ok, handle} = CRAM.open("test/fixtures/decode/no_ref.cram")
{:ok, info} = CRAM.info(handle)
true = info.supported
:ok = CRAM.close(handle)
```

## Layout

See `tutorials/assets/02-bam-cram.txt`.

```
BAM:  BGZF( header | record | record | ... )
CRAM: definition | header container | data container* | EOF
```

## What can go wrong

Converting BAM to CRAM with a reference the next reader does not have. `needs_ref.cram` without a provider returns `reason: :reference_missing`. Treating a multi-reference container (reference sequence id -2) as a single-sequence BAM slice is a different layout; this reader does not rewrite it into BAM.

## Exercise

Name three things the CRAM info line shows that the BAM `@HD`/`@SQ` header does not: the CRAM version, the container count, and the block methods.

## Links

- CRAMv3 §8.4 and §10: https://samtools.github.io/hts-specs/CRAMv3.pdf
- `CRAM.info/1`, `docs/compatibility.md`, `docs/specification-notes.md`
