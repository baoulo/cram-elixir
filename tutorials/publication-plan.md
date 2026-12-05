# Publication plan

This is a suggested sequence, not a calendar and not an instruction to publish.

1. The Stage 5 editorial pass set every article to `status: draft`, with a session and an ASCII layout under `tutorials/assets/`. `mix cram.tutorials` checks the fences.
2. A person who knows CRAM reads `series-introduction.md`'s review checklist against the code at the recorded commit.
3. Only after that review, and a separate approval, change status and publish outside this repository.

Do not publish automatically. Do not describe a draft as externally reviewed. Do not announce Hex availability; this package is not published.

Internal order, each article after its dependency in `series-introduction.md`:

1. Why CRAM exists (article 1)
2. What changes relative to BAM (article 2)
3. Containers and blocks (article 3)
4. Inspecting a file without decoding records (article 5)
5. Reference policy (articles 4 and 6)
6. Streaming records (article 7)
7. Indexes (article 8)
8. Limits, codecs, and losslessness (article 9)

SEO notes stay descriptive: "CRAM container layout", "Elixir CRAM reader limits". No performance slogans.
