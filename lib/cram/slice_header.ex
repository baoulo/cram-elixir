defmodule CRAM.SliceHeader do
  @moduledoc """
  Fields from an uncompressed slice header block (CRAMv3 §8.5).

  `external_reference` is false when the 16-byte MD5 is all zeros or when the
  slice names an embedded reference block. Inspection records that flag and
  does not fetch bases.
  """

  alias CRAM.Error
  alias CRAM.Itf8
  alias CRAM.Ltf8

  defstruct [
    :reference_sequence_id,
    :alignment_start,
    :alignment_span,
    :record_count,
    :record_counter,
    :block_count,
    :block_content_ids,
    :embedded_reference_id,
    :reference_md5,
    :external_reference
  ]

  @typedoc """
  An uncompressed slice header.

    * `:reference_sequence_id` — reference id, or `-1` when unmapped
    * `:alignment_start` — start stored in the slice header
    * `:alignment_span` — span stored in the slice header
    * `:record_count` — records in the slice
    * `:record_counter` — record counter
    * `:block_count` — number of following content ids
    * `:block_content_ids` — those content ids
    * `:embedded_reference_id` — content id of an embedded reference, or `-1`
    * `:reference_md5` — 16 raw MD5 bytes
    * `:external_reference` — true when the MD5 is not all zeros and the
      embedded id is `-1`

      iex> %CRAM.SliceHeader{embedded_reference_id: -1, external_reference: true, reference_md5: <<1::128>>}.external_reference
      true
  """
  @type t :: %__MODULE__{
          reference_sequence_id: integer(),
          alignment_start: integer(),
          alignment_span: integer(),
          record_count: non_neg_integer(),
          record_counter: non_neg_integer(),
          block_count: non_neg_integer(),
          block_content_ids: [integer()],
          embedded_reference_id: integer(),
          reference_md5: binary(),
          external_reference: boolean()
        }

  @zero_md5 <<0::128>>

  @doc """
  Parse an uncompressed slice header.

  `data` is the raw block payload. Returns `{:ok, slice}`. A short payload
  is `reason: :truncated`. A negative record count, counter, or block count
  is `reason: :bad_header`. Does not raise and does not fetch a reference.

      iex> body =
      ...>   CRAM.Itf8.encode!(0) <>
      ...>     CRAM.Itf8.encode!(1) <>
      ...>     CRAM.Itf8.encode!(8) <>
      ...>     CRAM.Itf8.encode!(2) <>
      ...>     CRAM.Ltf8.encode!(0) <>
      ...>     CRAM.Itf8.encode!(0) <>
      ...>     CRAM.Itf8.encode!(-1) <>
      ...>     <<1::128>>
      iex> {:ok, slice} = CRAM.SliceHeader.parse(body)
      iex> {slice.record_count, slice.embedded_reference_id, slice.external_reference}
      {2, -1, true}
      iex> {:error, error} = CRAM.SliceHeader.parse(<<0>>)
      iex> error.reason
      :truncated
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, Error.t()}
  def parse(data) when is_binary(data) do
    with {:ok, ref_id, rest} <- itf8(data),
         {:ok, start, rest} <- itf8(rest),
         {:ok, span, rest} <- itf8(rest),
         {:ok, records, rest} <- nonneg(itf8(rest), "slice record count"),
         {:ok, counter, rest} <- nonneg(ltf8(rest), "slice record counter"),
         {:ok, blocks, rest} <- nonneg(itf8(rest), "slice block count"),
         {:ok, ids, rest} <- ids(rest, blocks),
         {:ok, embedded, rest} <- itf8(rest),
         {:ok, md5, _tags} <- md5(rest) do
      {:ok,
       %__MODULE__{
         reference_sequence_id: ref_id,
         alignment_start: start,
         alignment_span: span,
         record_count: records,
         record_counter: counter,
         block_count: blocks,
         block_content_ids: ids,
         embedded_reference_id: embedded,
         reference_md5: md5,
         external_reference: md5 != @zero_md5 and embedded == -1
       }}
    end
  end

  defp ids(rest, 0), do: {:ok, [], rest}

  defp ids(rest, n) when n > 0 do
    Enum.reduce_while(1..n, {:ok, [], rest}, fn _i, {:ok, acc, rest} ->
      case itf8(rest) do
        {:ok, id, rest} -> {:cont, {:ok, [id | acc], rest}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, acc, rest} -> {:ok, Enum.reverse(acc), rest}
      {:error, error} -> {:error, error}
    end
  end

  defp md5(<<md5::binary-size(16), rest::binary>>), do: {:ok, md5, rest}

  defp md5(_rest) do
    {:error, Error.new(reason: :truncated, detail: "slice header MD5 is short")}
  end

  defp itf8(data) do
    case Itf8.decode(data) do
      {:ok, value, rest} ->
        {:ok, value, rest}

      {:error, :truncated} ->
        {:error, Error.new(reason: :truncated, detail: "slice header ended early")}
    end
  end

  defp ltf8(data) do
    case Ltf8.decode(data) do
      {:ok, value, rest} ->
        {:ok, value, rest}

      {:error, :truncated} ->
        {:error, Error.new(reason: :truncated, detail: "slice header ended early")}
    end
  end

  defp nonneg({:ok, value, rest}, _label) when value >= 0, do: {:ok, value, rest}

  defp nonneg({:ok, _value, _rest}, label) do
    {:error, Error.new(reason: :bad_header, detail: label <> " is negative")}
  end

  defp nonneg({:error, error}, _label), do: {:error, error}
end
