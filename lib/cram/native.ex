defmodule CRAM.Native do
  @moduledoc """
  Internal. Loads the noodles-cram NIF. Not part of the supported API.
  """

  # The Hex package includes the checksum file, so `:dev` and `:test` download
  # the NIF. `CRAM_BUILD=1`, or a checkout with no checksum file, compiles it.

  mix_config = Mix.Project.config()
  version = mix_config[:version]
  github_url = mix_config[:source_url]
  checksum_path = Path.expand("../../checksum-Elixir.CRAM.Native.exs", __DIR__)

  use RustlerPrecompiled,
    otp_app: :cram,
    crate: "cram_nif",
    path: "native/cram_nif",
    mode: :release,
    base_url: "#{github_url}/releases/download/v#{version}",
    version: version,
    targets: [
      "aarch64-apple-darwin",
      "x86_64-apple-darwin",
      "x86_64-unknown-linux-gnu",
      "aarch64-unknown-linux-gnu",
      "x86_64-pc-windows-msvc"
    ],
    force_build:
      System.get_env("CRAM_BUILD") in ["1", "true"] or
        System.get_env("RUSTLER_PRECOMPILED_FORCE_BUILD") in ["1", "true"] or
        not File.exists?(checksum_path)

  @doc false
  def open(_source, _references, _batch_size), do: {:error, :native_unavailable, ""}

  @doc false
  def next_batch(_decoder), do: {:error, :native_unavailable, ""}

  @doc false
  def query(_source, _references, _index, _region, _batch_size),
    do: {:error, :native_unavailable, ""}

  @doc false
  def cancel(_decoder), do: :ok
end
