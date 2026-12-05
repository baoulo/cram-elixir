# Fixture provenance

| File | Origin | License |
| --- | --- | --- |
| `tiny.cram` | Built by `TinyCram` in `test/support/tiny_cram.ex`. Synthetic file id `cram-elixir-fixture!`, reference name `sq0`, length 8. The MD5 is of the ASCII bases `TTCACCCA`. Those bases are not stored as a read. No study accession, no patient identifier. | Generated in this repository. No upstream license. |

Malformed inputs in `test/cram/inspector_test.exs` are derived from this builder at runtime and are not separate files.

The samtools comparison does not commit its output. It runs `samtools` 1.25 (`view -C -T ref.fa -o out.cram in.sam`, then `view -H`) against a temporary synthetic SAM and FASTA.
