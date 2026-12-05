defmodule CRAM.Error do
  @moduledoc """
  Structured CRAM error.

  `reason` is one of a fixed set of atoms chosen by this library. It is never
  created from bytes in a file. `detail` is a short explanation written by the
  library. `data` holds safe integers and flags, not sequence bases.
  """

  defexception format: :cram,
               path: nil,
               offset: nil,
               reason: :unknown,
               detail: "",
               data: %{}

  @typedoc """
  A CRAM error.

    * `:format` — always `:cram`
    * `:path` — file path when the source has one, otherwise `nil`
    * `:offset` — byte offset when one is known, otherwise `nil`
    * `:reason` — fixed atom, never derived from file bytes
    * `:detail` — short library text. Empty when there is nothing to add
    * `:data` — small map of integers, names, or checksums. Not sequence bases

      iex> %CRAM.Error{reason: :truncated, detail: "file ended", offset: 4}
      ...> |> Map.get(:reason)
      :truncated
  """
  @type t :: %__MODULE__{
          format: :cram,
          path: Path.t() | nil,
          offset: non_neg_integer() | nil,
          reason: atom(),
          detail: String.t(),
          data: map()
        }

  @doc """
  Build an error struct without raising.

  `attrs` is a keyword list or a map of the struct fields. Unknown keys raise
  `KeyError`. This function does not raise `CRAM.Error`.

      iex> error = CRAM.Error.new(reason: :truncated, detail: "file ended", offset: 4)
      iex> error.reason
      :truncated
  """
  @spec new(keyword() | map()) :: t()
  def new(attrs) when is_list(attrs) or is_map(attrs) do
    struct!(__MODULE__, attrs)
  end

  @doc """
  Format the error for `Exception.message/1` and `raise/1`.

  The text is `cram`, the path and offset when they are set, then the reason
  and detail. An empty detail is omitted. Raising `CRAM.Error` uses this text.

      iex> error = CRAM.Error.new(path: "example.cram", offset: 26, reason: :truncated, detail: "header ended")
      iex> Exception.message(error)
      "cram example.cram at offset 26: truncated: header ended"

      iex> raise CRAM.Error, reason: :overflow, detail: "ITF-8 value is outside int32"
      ** (CRAM.Error) cram: overflow: ITF-8 value is outside int32
  """
  @impl true
  def message(%__MODULE__{} = error) do
    [
      Atom.to_string(error.format),
      path_fragment(error.path),
      offset_fragment(error.offset),
      ": ",
      Atom.to_string(error.reason),
      detail_fragment(error.detail)
    ]
    |> IO.iodata_to_binary()
  end

  defp path_fragment(nil), do: ""
  defp path_fragment(path), do: [" ", to_string(path)]

  defp offset_fragment(nil), do: ""

  defp offset_fragment(offset) when is_integer(offset),
    do: [" at offset ", Integer.to_string(offset)]

  defp detail_fragment(""), do: ""
  defp detail_fragment(detail) when is_binary(detail), do: [": ", detail]
end
