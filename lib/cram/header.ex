defmodule CRAM.Header do
  @moduledoc """
  SAM header text stored in a CRAM file, plus the fields this library reads.

  Unknown header lines are kept as binaries in `other`. Tag names from the file
  stay strings. They are never turned into atoms.
  """

  defstruct [:raw, :version, :sort_order, :sequences, :read_groups, :programs, :comments, :other]

  defmodule Sequence do
    @moduledoc """
    One `@SQ` line. `length` is the `LN` integer. `md5` is the `M5` hex string
    when present, otherwise `nil`.
    """

    defstruct [:name, :length, :md5, :fields]

    @typedoc """
    One reference sequence from `@SQ`.

      * `:name` — `SN`, or `nil` when the tag is absent
      * `:length` — `LN` as a non-negative integer
      * `:md5` — `M5`, or `nil` when the tag is absent
      * `:fields` — every tag on the line, with string keys

        iex> %CRAM.Header.Sequence{name: "sq0", length: 8}.name
        "sq0"
    """
    @type t :: %__MODULE__{
            name: String.t() | nil,
            length: non_neg_integer() | nil,
            md5: String.t() | nil,
            fields: %{optional(String.t()) => String.t()}
          }
  end

  @typedoc """
  A parsed SAM header.

    * `:raw` — the header text that was parsed
    * `:version` — `@HD` `VN`, or `nil`
    * `:sort_order` — `@HD` `SO`, or `nil`
    * `:sequences` — `@SQ` lines, in file order
    * `:read_groups` — `@RG` lines as string-keyed maps
    * `:programs` — `@PG` lines as string-keyed maps
    * `:comments` — `@CO` text, without the type tag
    * `:other` — lines this parser does not classify

      iex> {:ok, header} = CRAM.Header.parse("@HD\\tVN:1.6\\n")
      iex> header.version
      "1.6"
  """
  @type t :: %__MODULE__{
          raw: binary(),
          version: String.t() | nil,
          sort_order: String.t() | nil,
          sequences: [Sequence.t()],
          read_groups: [map()],
          programs: [map()],
          comments: [String.t()],
          other: [binary()]
        }

  @doc """
  Parse SAM header `text`.

  Returns `{:ok, header}`. An `@SQ` line without `LN` is
  `reason: :bad_header`. An `LN` that is not a non-negative integer is the
  same reason. Tag names stay strings. Does not raise.

      iex> text = "@HD\\tVN:1.6\\tSO:unsorted\\n@SQ\\tSN:sq0\\tLN:8\\tM5:be19336b7e15968f7ac7dc82493d9cd8\\n"
      iex> {:ok, header} = CRAM.Header.parse(text)
      iex> hd(header.sequences).name
      "sq0"
      iex> {:error, missing} = CRAM.Header.parse("@SQ\\tSN:sq0\\n")
      iex> missing.detail
      "@SQ line is missing LN"
      iex> {:error, bad} = CRAM.Header.parse("@SQ\\tSN:sq0\\tLN:x\\n")
      iex> bad.detail
      "@SQ LN is not a non-negative integer"
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, CRAM.Error.t()}
  def parse(text) when is_binary(text) do
    text
    |> String.split("\n")
    |> Enum.reduce_while({:ok, empty(text)}, &parse_line/2)
  end

  defp empty(text) do
    %__MODULE__{
      raw: text,
      version: nil,
      sort_order: nil,
      sequences: [],
      read_groups: [],
      programs: [],
      comments: [],
      other: []
    }
  end

  defp parse_line("", {:ok, header}), do: {:cont, {:ok, header}}

  defp parse_line(line, {:ok, header}) do
    case line do
      "@HD" <> _ ->
        {:cont, {:ok, put_hd(header, fields(line))}}

      "@SQ" <> _ ->
        case put_sq(header, fields(line)) do
          {:ok, header} -> {:cont, {:ok, header}}
          {:error, error} -> {:halt, {:error, error}}
        end

      "@RG" <> _ ->
        {:cont, {:ok, %{header | read_groups: header.read_groups ++ [fields(line)]}}}

      "@PG" <> _ ->
        {:cont, {:ok, %{header | programs: header.programs ++ [fields(line)]}}}

      "@CO" <> rest ->
        {:cont, {:ok, %{header | comments: header.comments ++ [String.trim_leading(rest, "\t")]}}}

      _other ->
        {:cont, {:ok, %{header | other: header.other ++ [line]}}}
    end
  end

  defp put_hd(header, fields) do
    %{header | version: Map.get(fields, "VN"), sort_order: Map.get(fields, "SO")}
  end

  defp put_sq(header, fields) do
    case Map.fetch(fields, "LN") do
      {:ok, raw} ->
        case Integer.parse(raw) do
          {length, ""} when length >= 0 ->
            sequence = %Sequence{
              name: Map.get(fields, "SN"),
              length: length,
              md5: Map.get(fields, "M5"),
              fields: fields
            }

            {:ok, %{header | sequences: header.sequences ++ [sequence]}}

          _ ->
            {:error,
             CRAM.Error.new(
               reason: :bad_header,
               detail: "@SQ LN is not a non-negative integer",
               data: %{}
             )}
        end

      :error ->
        {:error, CRAM.Error.new(reason: :bad_header, detail: "@SQ line is missing LN")}
    end
  end

  defp fields(line) do
    line
    |> String.split("\t")
    |> Enum.drop(1)
    |> Enum.reduce(%{}, fn token, acc ->
      case String.split(token, ":", parts: 2) do
        [key, value] when byte_size(key) > 0 -> Map.put(acc, key, value)
        _ -> acc
      end
    end)
  end
end
