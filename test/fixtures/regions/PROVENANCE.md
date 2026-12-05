# Region fixtures

Synthetic only. Reference `sq0`, bases `TTCACCCA`. Reads are `read1` (SAM position 1, `4M`, `TTCA`), `read3` (position 5, `4M`, `CCCA`), and unmapped `read2` (`AAAA`).

Built on 2026-11-30 with samtools 1.25 / htslib 1.25:

```
samtools view -C --output-fmt-option no_ref -o sample.cram in.sam
samtools index sample.cram
```

The CRAI text, after gzip, is:

```
0	1	8	370	196	125
-1	0	0	709	187	80
```

`samtools view sample.cram sq0:1-4` returned `read1`. `sq0:5-8` returned `read3`. `sq0:9-9` returned nothing. `samtools view sample.cram '*'` returned `read2`. No sequence here comes from a study or a patient.
