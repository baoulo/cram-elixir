# Decode fixtures

Synthetic only. Reference name `sq0`, bases `TTCACCCA`, MD5 `be19336b7e15968f7ac7dc82493d9cd8`. Read names are `read1` and `read2`.

Built on 2026-11-30 with samtools 1.25 / htslib 1.25:

```
samtools view -C -T ref.fa -o needs_ref.cram in.sam
samtools view -C --output-fmt-option no_ref -o no_ref.cram in.sam
```

`needs_ref.cram` stores the read against the external reference. `no_ref.cram` keeps the bases in the file. `in.sam` is the input. No sequence here comes from a study or a patient.
