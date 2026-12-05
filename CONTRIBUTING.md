# Contributing

## Setup

Elixir `~> 1.18`. This checkout pins Elixir 1.20.2 / OTP 28.3 and Rust 1.97.1 in `.tool-versions`. CI runs Elixir 1.20/OTP 29, 1.19/OTP 28, and 1.18/OTP 27 on `ubuntu-latest`, and builds precompiled NIFs for the five targets in `.github/workflows/ci.yml`.

People who install `cram` from Hex download a precompiled NIF in `:dev` and `:test`. They do not need Rust. This checkout does not contain `checksum-Elixir.CRAM.Native.exs`, so `mix test` here compiles `native/cram_nif`. Rust 1.91 or newer is required for that build. `CRAM_BUILD=1` forces a source build for a Hex install too. samtools is the differential oracle and is not linked. Tests tagged `:samtools` are skipped when the binary is absent, and a report must say **not run** rather than passed.

```shell
mix deps.get
mix ci
```

`mix ci` runs the same Mix steps as `.github/workflows/ci.yml`: `compile --warnings-as-errors`, `format --check-formatted`, `credo --strict`, `doctor`, `test --cover`, and `docs --warnings-as-errors`. It then runs `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, and `cargo test` in `native/cram_nif`. The workflow runs those Cargo commands once, on Elixir 1.18 / OTP 27.

`mix dialyzer` is optional and is not part of CI. Do not treat a green Dialyzer run as evidence that a parser is safe.

## Rules that are easy to break

- Do not create atoms from bytes read out of a file.
- Do not allocate from a size field before checking it against the configured maximum.
- Do not fetch a reference over the network unless the caller passed `allow_network: true`.
- Do not log sequence bases, and do not put them on an error.
- Do not describe a feature as conforming if `docs/compatibility.md` does not list it as tested.
- Do not publish to Hex from a laptop, and do not push, unless the maintainer asked for that in the same request. A release is the tag `vX.Y.Z`, which runs `.github/workflows/release.yml`.
- Keep stage reports in `docs/stages/` honest about tests that were not run.

## Commits

Commit messages should say why the change exists. Do not add `Co-authored-by` trailers.

## Fixtures

Synthetic reads and references only. Names like `sq0` and `read1`. No patient sequences, accessions from real studies, or unlicensed figures. Record provenance in `test/fixtures/PROVENANCE.md` when a fixture is added.
