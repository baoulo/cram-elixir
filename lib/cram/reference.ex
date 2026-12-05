defmodule CRAM.Reference do
  @moduledoc """
  Explicit reference lookup.

  Passing a provider to `CRAM.open/2` stores it on the handle. Container
  inspection does not call `fetch/3`.
  """

  alias CRAM.Error

  @doc """
  Fetch `name` from `provider` and check `expected_md5`.

  `provider` is a struct whose module implements `CRAM.ReferenceProvider`.
  `name` is a binary. `expected_md5` is a hex string or `nil`.

  Returns `{:ok, bases}` or `{:error, %CRAM.Error{}}`. A value that is not a
  struct is `reason: :reference_missing` and does not raise. The provider's
  own errors pass through unchanged.

      iex> {:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
      iex> CRAM.Reference.fetch(local, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
      {:ok, "TTCACCCA"}
      iex> {:error, error} = CRAM.Reference.fetch(:nope, "sq0", nil)
      iex> error.reason
      :reference_missing
  """
  @spec fetch(term(), String.t(), String.t() | nil) :: {:ok, binary()} | {:error, Error.t()}
  def fetch(%module{} = provider, name, expected_md5) when is_atom(module) and is_binary(name) do
    module.fetch(provider, name, expected_md5)
  end

  def fetch(provider, _name, _expected_md5) do
    {:error,
     Error.new(
       reason: :reference_missing,
       detail: "reference provider is not a struct",
       data: %{provider: inspect(provider)}
     )}
  end
end
