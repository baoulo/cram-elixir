# Release checklist

A release is the tag `vX.Y.Z`. The tag must match `version` in `mix.exs`. Pushing that tag runs `.github/workflows/release.yml`: the test matrix, then one precompiled NIF per target. Those archives are the GitHub release assets. The publish job writes `checksum-Elixir.CRAM.Native.exs` from those assets and includes it in the Hex package. That file is what makes `:dev` and `:test` download the NIF. A package published without it compiles from source. The release notes are `docs/release-notes/release-notes-vX.Y.Z.md` when that file exists. Otherwise the workflow uses the newest `CHANGELOG.md` section.

The repository secret `HEX_API_KEY` must be set before the first publish. The workflow publishes only from `baoulo/cram-elixir`.

## Before the tag

- `CHANGELOG.md` has a `## X.Y.Z` section, and that version is the one in `mix.exs`
- `docs/release-notes/release-notes-vX.Y.Z.md` is optional. When it is absent, the GitHub release uses the newest `CHANGELOG.md` section
- `docs/compatibility.md` still lists writing, CRAM 2.1 decode, and default network reference as unsupported
- samtools comparisons are either a recorded pass or still **not run**. Do not write "compatible with samtools" from a skipped test
- `mix ci`
- No `Co-authored-by` trailer

## Tag

```shell
git tag v0.1.0
git push origin v0.1.0
```

Do not run `mix hex.publish` from a laptop once the workflow is the release path. A second publish of the same version is rejected by Hex.

## Out of this release

- `CRAM.write/3`
- CRAM 2.1 decode
- Network reference lookup without `allow_network: true`
- Data-series codecs reimplemented in Elixir
- A conformance claim from the synthetic samtools comparisons
- Dialyzer as a required check. It stays optional and is not in the workflow
