# Series introduction

Draft index for nine articles about reading CRAM from Elixir. Unpublished. Not externally reviewed. Stage 5 filled every article to `status: draft`. The review checklist below is for a person. This run did not check those boxes.

CRAM stores sequence alignments by recording how each read differs from a reference, plus a SAM header and a container of compressed blocks. BAM stores the alignments themselves inside BGZF. The series explains that difference, then the bytes, then the parts this library actually implements.

## Dependencies

- Article 1 stands alone as motivation.
- Article 2 depends on 1.
- Article 3 depends on 1. It is the format tour.
- Article 4 depends on 3.
- Article 5 depends on 3 and on `CRAM.open/2` (Stage 1). The Stage 0 file is an outline.
- Article 6 depends on 4 and on `CRAM.ReferenceProvider` (Stage 2).
- Article 7 depends on 5 and 6, and on the decoder (Stage 3).
- Article 8 depends on 7 and on CRAI (Stage 4).
- Article 9 depends on 2, 7, and 8.

## Suggested reading order

1, 2, 3, 5, 4, 6, 7, 8, 9. That order is a suggestion, not a publication date.

## Citation list

- GA4GH CRAM 3.1, hts-specs printing `07a4382` (4 Jun 2025): https://samtools.github.io/hts-specs/CRAMv3.pdf
- CRAM codecs, hts-specs `563e8ab` (7 Apr 2025): https://samtools.github.io/hts-specs/CRAMcodecs.pdf
- CRAM 2.1, hts-specs `703ef9b` (2 Feb 2023): https://samtools.github.io/hts-specs/CRAMv2.1.pdf
- SAM tags, hts-specs `510c107` (11 Aug 2026): https://samtools.github.io/hts-specs/SAMtags.pdf
- Fritz, Leinonen, Cochrane, Birney, Genome Research 2011, doi:10.1101/gr.114819.110 (cited by the CRAM spec as the reference-compression paper)
- HTSlib / samtools: https://www.htslib.org/
- noodles-cram 0.103.0, MIT: https://github.com/zaeleus/noodles

## Review checklist

For a reviewer who already knows CRAM:

- [ ] File definition, container header, and EOF match printing `07a4382`.
- [ ] 3.0 versus 3.1 is described as a codec-list change, not a new container layout.
- [ ] Reference retrieval is offline unless the text shows an explicit opt-in.
- [ ] Coordinate bases (SAM 1-based positions versus container or CRAI numbers) match `docs/specification-notes.md` and a samtools transcript.
- [ ] No patient-derived sequence or identifier.
- [ ] No conformance or speed claim without a recorded run.
- [ ] Every runnable fence was executed at the commit named in the front matter.
- [ ] Unsupported writer, CRAM 2.1 decode, and unimplemented codecs are visible.
