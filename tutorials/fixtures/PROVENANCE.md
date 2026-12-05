# Tutorial fixture provenance

`sq0.fa` is an invented FASTA record. The name is `sq0`. The bases, after the SAM MD5 normalization (uppercase, whitespace removed), are `TTCACCCA`. The MD5 is `be19336b7e15968f7ac7dc82493d9cd8`, the same checksum as `@SQ` `M5` in `test/fixtures/tiny.cram`.

No sequence in this directory comes from a study, a patient, or a public reference genome.

`sample.bam` is the same synthetic SAM as `test/fixtures/decode/in.sam`, written on 2026-11-30 with samtools 1.25:

```
samtools view -b -o tutorials/fixtures/sample.bam test/fixtures/decode/in.sam
```
