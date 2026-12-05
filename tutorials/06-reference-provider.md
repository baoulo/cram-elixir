---
title: "Building a Safe Reference Provider and Cache"
abstract: "The reference is an input with a checksum, a privacy boundary, and a default of staying on disk."
stage: 2
status: draft
date: 2026-11-30
keywords: [fasta, md5, refget, cache]
prerequisites: ["04-reference-compression.md"]
reading_time: "12 minutes"
library_commit: "stage 5"
references:
  - https://samtools.github.io/hts-specs/CRAMv3.pdf
  - https://samtools.github.io/hts-specs/SAMv1.pdf
---

# Building a Safe Reference Provider and Cache

## The problem

Once a slice says the reference is required, something must return those bases. Fetching them from the network during a parse makes the read unreproducible and can send sequence identifiers to a third party. Caching them without checking `M5` pins the wrong genome under a familiar name.

## On disk

CRAMv3 §8.3 stores the SAM header, including `@SQ` `SN`, `LN`, and `M5`. The SAM MD5 is the digest of the sequence with ASCII whitespace removed and letters upper-cased. §8.5 puts a 16-byte MD5 on each slice header, plus an embedded-reference block id. Sixteen zero bytes mean the slice does not need an external sequence. An embedded id other than `-1` means the bases, if present, are inside the container.

This library reads that flag from an uncompressed slice header and stops. It does not reconstruct the slice.

## Standard versus this library

The specification does not require a particular FASTA reader. This library keeps lookup explicit:

```elixir
{:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
{:ok, "TTCACCCA"} = CRAM.Reference.fetch(local, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
```

`CRAM.open/2` may store a provider under `:reference`. `CRAM.info/1` and `CRAM.containers/1` do not call it. `CRAM.Reference.Refget` is a separate struct. Its default `allow_network` is false, and `open/2` does not build one.

`CRAM.Reference.Cache` writes an accepted sequence into a directory the caller created. The filename is the 32-digit checksum. A hit is hashed again before the bases are returned.

## Runnable example

`tutorials/fixtures/sq0.fa` is the invented record `sq0` with the letters `tt ca` and `ccca` split across lines. The session below was run with `mix run` on 2026-11-30.

```
match: {:ok, "TTCACCCA"}
```

The same provider, asked for checksum `00000000000000000000000000000000`, returned:

```
%CRAM.Error{
  reason: :reference_checksum_mismatch,
  detail: "reference checksum does not match",
  data: %{
    name: "sq0",
    expected_md5: "00000000000000000000000000000000",
    actual_md5: "be19336b7e15968f7ac7dc82493d9cd8"
  }
}
```

`inspect/1` of that error does not contain `TTCACCCA`. A second fetch through `CRAM.Reference.Cache` read the file named by the checksum and returned the same bases. `CRAM.Reference.Refget.new("http://127.0.0.1:9")` returned `reason: :network_disabled` and did not connect. Opening `test/fixtures/tiny.cram` with the local provider still reported only the header reference `%{name: "sq0", length: 8, md5: "be19336b7e15968f7ac7dc82493d9cd8"}`.

## Layout

See `tutorials/assets/06-provider.txt`.

```
caller FASTA -> normalize -> MD5 -> accept or error
                         \-> cache directory keyed by checksum
Refget URL -> only if allow_network: true
slice header (raw) -> external_reference flag, no fetch
```

## What can go wrong

A FASTA that matches `SN` and not `M5` returns `:reference_checksum_mismatch`. An empty record and an unknown name return `:reference_missing`. A checksum that is not 32 hex digits is rejected before it can be used as a cache path. A declared sequence longer than `:max_sequence_bytes` (default 64 MiB) returns `:allocation_limit` and does not return the bases. A tampered cache file fails the recheck and is not served.

An embedded or all-zero slice MD5 is recorded on the block and does not call the provider. A gzip-compressed slice header is left unparsed, so it also does not fetch.

## Exercise

Point `CRAM.Reference.Local` at `tutorials/fixtures/sq0.fa`, request `sq0` with a 32-digit checksum of zeros, and confirm `error.data` has `:name`, `:expected_md5`, and `:actual_md5`, and that `inspect(error)` does not contain the bases.

## Links

- `CRAM.ReferenceProvider`, `CRAM.Reference.Local`, `CRAM.Reference.Cache`, `CRAM.Reference.Refget`, `CRAM.SliceHeader`
- CRAMv3 §8.3 and §8.5
- SAM `M5` normalization
