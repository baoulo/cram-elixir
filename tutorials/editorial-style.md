# Editorial style

These articles are a technical series for people who can read code and do not already know CRAM. Drafts stay unpublished until a separate approval. Do not call a draft reviewed.

## Voice

Concise, precise, curious, mildly skeptical. Concrete examples. Name the trade-off. Skip hype and first-person lab anecdotes. Do not invent a story about a sequencing run.

Define a specialist term the first time it appears, with the same meaning the specification uses. Do not simplify a term into something false. "Reference-based" does not mean "the file contains no reads". "Lossless" describes a preservation policy, not every codec or every writer flag.

## Shape of each article

1. The problem, before any code.
2. The on-disk format and a short historical note (CRAM 1 through 3.1; see CRAMv3 §15.2).
3. What the specification requires, separate from what this library chose.
4. A reproducible example: command, fixture, and the output actually observed. If the API does not exist yet, say `placeholder` and name the stage that replaces it.
5. A diagram or an explicit ASCII layout. Figures are original. No unlicensed scientific images. No patient data.
6. A failure case: truncated file, bad checksum, missing reference, or a codec this build does not decode.
7. Limitations and performance consequences. No throughput number unless `docs/benchmarks/` records a real run.
8. Links to the specification and to the modules that implement the piece.
9. One exercise a reader can run.

## Front matter

Every article starts with title, abstract, stage, status (`outline`, `draft`, or `ready`), date, keywords, prerequisites, estimated reading time, tested library commit or tag, and reference links. `ready` still means unpublished.

## Fixtures

Synthetic names (`sq0`, `read1`) and short invented bases. Record provenance next to the file. Do not paste sequences from public studies into the tutorial.

## Claims

Do not write "spec compliant", "production ready", or "faster than samtools" unless a conformance report or a benchmark file in this repo shows it, with tool versions and hardware. Prefer "the Stage N tests compare this function with samtools 1.25 on the synthetic fixture".
