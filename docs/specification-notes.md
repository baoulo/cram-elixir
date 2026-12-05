# Specification notes

Checked 2026-11-30 against the documents named in `docs/IMPLEMENTATION_PROMPT.md` (prompt dated 2026-11-02). None of the normative files changed after that prompt date.

## Documents

| Document | URL | Revision recorded | Date |
| --- | --- | --- | --- |
| CRAM v3.1 (normative for 3.0 and 3.1) | https://samtools.github.io/hts-specs/CRAMv3.pdf | printing `07a4382`; tex commit `07a438260e436c26a2b4f06336bfb4a938af7935` | tex 2025-06-04; PDF blob `9047cd10` 2026-04-21 |
| CRAM codecs | https://samtools.github.io/hts-specs/CRAMcodecs.pdf | `CRAMcodecs.tex` `563e8ab5613d4a6547d118920de4eab8412c7d6f` | 2025-04-07 |
| CRAM v2.1 (historical) | https://samtools.github.io/hts-specs/CRAMv2.1.pdf | `CRAMv2.1.tex` `703ef9b6e130ef0fcf9d7d3d98327a014742d0b3` | 2023-02-02 |
| SAM tags | https://samtools.github.io/hts-specs/SAMtags.pdf | `SAMtags.tex` `510c107ba89aa13113818c9e4fa3071283cb7f7b` | 2026-08-11 |

HTTP `Last-Modified` on the three PDFs was `Tue, 11 Aug 2026 20:20:39 GMT`, the same day as the SAMtags commit. That is a site rebuild. The CRAM v3 printing inside the PDF is still `07a4382` (4 Jun 2025).

License of the hts-specs text is Apache 2.0. This repository does not vendor the PDFs.

## What is mandatory for a 3.x reader

From CRAMv3 §6 and §15.2:

- File definition is 26 bytes: `CRAM`, major, minor, 20-byte file id.
- Valid major.minor values include 1.0, 2.0, 2.1, 3.0, and 3.1. This library will inspect 3.0 and 3.1. Older versions are detected and refused for decode.
- 3.0 and 3.1 share a container layout. 3.1 adds block compression methods 5–8 (rANS 4x16, adaptive arithmetic, fqzcomp, name tokeniser). Those codecs are defined in CRAMcodecs, not in the main v3 text.
- A file is a definition, one header container, zero or more data containers, and a required EOF container (§9). The EOF container is the 38-byte sequence in §9.
- Container headers (§7): int32 length, then ITF-8 / LTF-8 fields, landmarks, CRC32 of the preceding header bytes.
- Blocks (§8): method, content type, content id, compressed size, uncompressed size, data, CRC32.
- The first block of the header container holds the SAM header and may be raw or gzip only (§8.3). It starts with a positive int32 length, then the header text. `@SQ` `M5` is required unless the reference is embedded.
- CRC32 is the ITU-T V.42 polynomial `0x04C11DB7` (§4.1), which is `:erlang.crc32/1`. The EOF example writes it little-endian (`ee 63 01 4b` = 1258382318).

## Extensions and conventions, not core requirements

- SAM tag dictionary and optional tags (`SAMtags.pdf`). Unknown tags must be preserved, not dropped.
- CRAI is a separate text index used by samtools. It is not inside the CRAM container layout. The start column is the SAM 1-based position, and `0` means no position. See ambiguity 5.
- Container `starting position` (§7) and slice `alignment start` (§8.5) are specified as "the alignment start position" without an explicit 0-based or 1-based sentence in those tables. §8.4 says the `AP` series is 1-based when it is not a delta, and 0-based deltas against the slice alignment start. `%CRAM.Alignment` positions are SAM 1-based. The container field stays the stored integer and is not treated as a SAM position. CRAI is resolved in ambiguity 5.
- Appendix §15.1 recommends about 1 MB containers. That is guidance, not a format constraint. This library caps allocation with caller options instead of assuming 1 MB.
- Lossy quality presets are writer policies. The format can be lossless. A writer setting is not.

## Ambiguities

1. **CRC span.** §7 says the container CRC32 covers "all the preceding bytes in the container". The EOF table shows the CRC immediately after the landmark array and before the blocks. Stage 1 checked this: `:erlang.crc32` of those preceding bytes is `1339669765` (`05 bd d9 4f`), and the block CRC is `1258382318` (`ee 63 01 4b`). Both match the published EOF container. The implementation treats the container CRC as the header bytes before the CRC field, and each block CRC as the block bytes before its own CRC. samtools 1.25 produced a CRAM 3.1 file whose stored SAM header matched this parser after removing the `@PG` line that `samtools view -H` appends.
2. **ITF-8 sign.** The text describes an integer encoding, not a zigzag encoding. Negative values such as reference id `-1` appear in the EOF container as the five-byte pattern `ff ff ff ff 0f`, which is the two's-complement 32-bit pattern. This library encodes that way.
3. **Unused ITF-8 bits.** The five-byte form uses four low bits of the last byte. HTSlib masks them. This library masks them on decode and does not treat a non-zero high nibble as an error.
4. **CRAM 2.1 layout** differs (no 3.x checksums, different EOF). Stage 1 may parse the 26-byte definition far enough to report the version, then return `reason: :unsupported_version` for a container walk. Full 2.1 support is out of scope.
5. **CRAI alignment start.** samtools 1.25 wrote `0\t1\t8\t...` for a slice whose records start at SAM position 1 and together cover 8 bases, and `-1\t0\t0\t...` for the unmapped bin. The start column is therefore the SAM 1-based position, and `0` means "no position". Region strings `sq0:start-end` are 1-based and inclusive, matching `samtools view`. `sq0:1-4` on that file returned only `read1`, `sq0:5-8` returned only `read3`, `sq0:9-9` returned no records, and `*` returned the unmapped read. Those queries were recorded before the Stage 4 membership assertions.
6. **Codec byte 5 naming.** §8 says `rans4x16` for method 5. CRAMcodecs and the noodles changelog also say rANS Nx16. Treat method 5 as the 3.1 interleaved rANS codec, delegated to noodles-cram, not reimplemented here.
7. **Slice header array.** §8.5 writes `itf8[] block content ids` after `itf8 number of blocks`. This library reads `number of blocks` ITF-8 values and does not expect a second count. A 16-byte MD5 of zeros, or an embedded reference block id other than `-1`, is recorded as not requiring an external fetch. Only an uncompressed slice header block is parsed. Gzip slice headers stay compressed and do not trigger a fetch. Optional slice-header tags after the MD5 are not decoded.

## Reference software consulted, not followed against the text

- HTSlib / samtools 1.25 (local). Oracle for later differential tests. Not linked.
- noodles-cram 0.103.0 (MIT, 2026-11-20). Selected decode bridge. Upstream still calls the noodles API experimental. Pin the crate; do not float it.

If noodles and the written specification disagree, the specification wins and the difference is recorded in this file.
