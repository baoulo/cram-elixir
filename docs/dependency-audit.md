# Dependency audit

Recorded 2026-11-30. No package has been published.

## Hex name

`GET https://hex.pm/api/packages/cram` returned **404**. The name `cram` was free at the time of this check. It has not been reserved or published. Re-check before any future publish, which still requires an explicit approval.

## Elixir libraries

No existing Hex library implements CRAM. Searches turn up unrelated notebooks named "cram". This repository does not depend on `bam-elixir`, `asdf-elixir`, or Gnosis.

| Dependency | Version constraint | Use | License |
| --- | --- | --- | --- |
| stream_data | ~> 1.2 | property tests | MIT-style (Hex) |
| credo | ~> 1.7 | lint, dev/test only | MIT |
| dialyxir | ~> 1.4 | optional types, dev/test only | Apache-2.0 |
| ex_doc | ~> 0.38 | docs, dev only | Apache-2.0 |
| benchee | ~> 1.3 | benchmark harness, dev only | MIT |

Exact locked versions are in `mix.lock` after `mix deps.get`. None of these provide CRAM features. Codec and container behaviour in this repo is not "implemented" by listing them.

Refget uses OTP `:httpc` (`:inets`, `:ssl`, `:public_key` in `extra_applications`). There is no Hex HTTP client. The provider does not run unless the caller sets `allow_network: true`.

## Native decode bridge (compiled)

The NIF crate is `native/cram_nif`. `Cargo.lock` pins noodles-cram 0.103.0, noodles-fasta 0.69.0, and noodles-sam 0.94.0. Rustler is 0.38.0 on the Elixir side and `=0.38.0` in the crate. No other codec crate is linked. `libdeflate` is not enabled.

| Candidate | Decision | Why |
| --- | --- | --- |
| noodles-cram 0.103.0 | **selected**, Rustler NIF from Stage 3 | MIT. Reads and writes CRAM 3.0/3.1. MSRV 1.91; this machine has Rust 1.97.1. Maintained inside [zaeleus/noodles](https://github.com/zaeleus/noodles). API is marked experimental upstream, so the crate version is pinned. |
| HTSlib 1.25 / samtools 1.25 | oracle only | C library. Linking it would mean shipping C, a build of htslib, and a wider unsafe surface. The prompt asks for a comparison rather than assuming C is safer. samtools remains the external differential tool. |
| Supervised Port | documented fallback | Use only if a bounded dirty-CPU NIF cannot be cancelled between records. Do not start there. |
| Other Rust CRAM crates | not used | noodles is the maintained specification-oriented implementation. Adding a second codec stack would duplicate the bridge. |

Stage 3 will vendor the pin in `native/cram_nif/Cargo.lock`. The NIF receives sequences the Elixir reference provider already resolved. It does not open sockets.

## Toolchain actually used

The prompt's parent `.tool-versions` lists Elixir 1.20.2 and Erlang 29.0.4. OTP 29 is not installed here. This repo pins Elixir `1.20.2-otp-28` and Erlang `28.3.1` (erts 16.2). CI asks `erlef/setup-beam` for Elixir 1.20/OTP 29, 1.19/OTP 28, and 1.18/OTP 27 on `ubuntu-latest`. If a runner image cannot provide a pair, that job is **not run**, not passed.

samtools 1.25 / htslib 1.25 is installed locally (`/opt/homebrew/bin/samtools`). Stage 0 tests do not call it.
