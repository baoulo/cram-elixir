defmodule CRAM.Native do
  @moduledoc """
  Internal. Loads the noodles-cram NIF. Not part of the supported API.
  """

  # Compiles `native/cram_nif` while this module is compiled. A missing shared
  # library at runtime leaves the stubs below in place so inspection still works.

  @config Rustler.Compiler.compile_crate(
            :cram,
            [],
            otp_app: :cram,
            crate: :cram_nif,
            path: "native/cram_nif",
            mode: :release
          )

  @load_from @config.load_from

  for resource <- @config.external_resources do
    @external_resource resource
  end

  @on_load :load_nif

  @doc false
  def load_nif do
    {otp_app, path} = @load_from
    load_path = otp_app |> Application.app_dir(path) |> to_charlist()
    load_nif(load_path)
  end

  @doc false
  def load_nif(load_path) when is_list(load_path) do
    case :erlang.load_nif(load_path, 0) do
      :ok -> :ok
      {:error, {:reload, _reason}} -> :ok
      {:error, _reason} -> :ok
    end
  end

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
