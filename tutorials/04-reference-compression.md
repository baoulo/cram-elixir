---
title: "Reference-Based Compression Without Surprises"
abstract: "CRAM can omit bases that match a reference. Reconstructing them is a separate step with a checksum, and it is optional only when the writer kept the bases."
stage: 5
status: draft
date: 2026-11-30
keywords: [reference, md5, preservation map]
prerequisites: ["03-containers-slices-blocks.md"]
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://samtools.github.io/hts-specs/SAMv1.pdf
---

# Reference-Based Compression Without Surprises

## The problem

If a read matches the reference, the bases are redundant. A CRAM writer may store only the differences (read features in §11) and set preservation-map key `RR` so a reader knows a reference is required (§8.4). The surprise is a file that opens, parses, and then cannot emit bases because the reference was never shipped with it.

## On disk

Each `@SQ` line in the embedded SAM header should carry `M5`, the MD5 of the reference, unless the sequence is embedded (§8.3). A slice header carries a 16-byte MD5 of the reference bases in that slice's span (§8.5). Unmapped and multi-ref slices use 16 zero bytes. An embedded reference uses a block content id in the slice header, or `-1` when there is none.

MD5 for SAM is computed on the upper-cased sequence with whitespace removed. `CRAM.Reference.Local` implements that check before it returns bases.

## Standard versus this library

The specification does not require a network. Refget is an interoperability convention. The default here is a caller-supplied local FASTA. `CRAM.Reference.Refget` returns `reason: :network_disabled` unless `allow_network: true`. Inspection records the slice flag and does not fetch.

## Runnable example

`tutorials/fixtures/sq0.fa` is `sq0` with bases that normalize to `TTCACCCA`. The checksum is `be19336b7e15968f7ac7dc82493d9cd8`. Observed on 2026-11-30:

```elixir
{:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
{:ok, "TTCACCCA"} = CRAM.Reference.fetch(local, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
{:error, missing} = CRAM.Reference.fetch(local, "absent", "be19336b7e15968f7ac7dc82493d9cd8")
:reference_missing = missing.reason
```

`missing.data` is `%{name: "absent"}`. It does not contain bases. Decoding `test/fixtures/decode/needs_ref.cram` with this provider reconstructs the synthetic read. Decoding it with no provider returns `reason: :reference_missing` and the detail does not contain `TTCACCCA`.

## Layout

See `tutorials/assets/04-reference.txt`.

```
read bases = reference[start, start+len) rewritten by read features
slice MD5 must match those reference bases
```

## What can go wrong

Wrong reference, right name: `reason: :reference_checksum_mismatch`, with the name and both checksums, not the bases. An embedded or all-zero slice MD5 does not fetch. A gzip-compressed slice header is left unparsed, so inspection does not fetch for it either. Logging the sequence while reporting the mismatch would break the privacy rule this library follows.

## Exercise

Point `CRAM.Reference.Local` at `tutorials/fixtures/sq0.fa`, request `sq0` with 32 zero digits, and confirm the reason is `:reference_checksum_mismatch` and that `inspect/1` of the error does not contain `TTCACCCA`.

## Links

- CRAMv3 §8.3, §8.4 (`RR`), §8.5, §11: https://samtools.github.io/hts-specs/CRAMv3.pdf
- `CRAM.ReferenceProvider`, `CRAM.Reference.Local`, `CRAM.SliceHeader`
