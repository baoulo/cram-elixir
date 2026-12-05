defmodule CRAM.Crai do
  @moduledoc """
  A CRAM index (`.crai`) row.

  The six columns are the reference sequence id, alignment start, alignment
  span, container offset, slice offset, and slice size. samtools 1.25 writes
  the alignment start as a SAM 1-based position. `0` means the row has no
  position, which is how the unmapped bin is stored. Sequence id `-1` is the
  unmapped bin and is kept as `nil`.

  This module reads the text. It does not decode records.
  """

  alias CRAM.Error
  alias CRAM.Gzip

  @max_bytes 16 * 1024 * 1024
  @max_line 4_096

  defstruct [
    :reference_sequence_id,
    :alignment_start,
    :alignment_span,
    :container_offset,
    :slice_offset,
    :slice_size
  ]

  @typedoc """
  One index row.

    * `:reference_sequence_id` — sequence id, or `nil` for the unmapped bin
    * `:alignment_start` — 1-based start, or `0` when the row has no position
    * `:alignment_span` — span in bases
    * `:container_offset` — byte offset of the container
    * `:slice_offset` — offset of the slice inside the container
    * `:slice_size` — slice size in bytes

      iex> %CRAM.Crai{reference_sequence_id: nil, alignment_start: 0, alignment_span: 0, container_offset: 0, slice_offset: 0, slice_size: 0}.reference_sequence_id
      nil
  """
  @type t :: %__MODULE__{
          reference_sequence_id: non_neg_integer() | nil,
          alignment_start: non_neg_integer(),
          alignment_span: non_neg_integer(),
          container_offset: non_neg_integer(),
          slice_offset: non_neg_integer(),
          slice_size: non_neg_integer()
        }

  @doc """
  Read a `.crai` file.

  `path` is the index path. The bytes may be gzip or plain text. Returns
  `{:ok, rows}`. A missing file is `reason: :index_missing`. A line above
  4096 bytes, or text above 16 MiB, is `reason: :allocation_limit`. Does not
  decode records and does not raise.

      iex> {:ok, [mapped | _]} = CRAM.Crai.read("test/fixtures/regions/sample.cram.crai")
      iex> mapped.alignment_start
      1
      iex> {:error, error} = CRAM.Crai.read("test/fixtures/missing.crai")
      iex> error.reason
      :index_missing
  """
  @spec read(Path.t()) :: {:ok, [t()]} | {:error, Error.t()}
  def read(path) when is_binary(path) do
    case File.read(path) do
      {:ok, bytes} ->
        parse(bytes, path)

      {:error, _posix} ->
        {:error, Error.new(path: path, reason: :index_missing, detail: "CRAI file is missing")}
    end
  end

  @doc """
  Parse CRAI text or gzip bytes.

  `bytes` is the file contents. `path` is optional and is stored on errors.
  Six tab-separated columns are required. Sequence id `-1` becomes `nil`.
  A start of `0` stays `0`. A bad column is `reason: :bad_header`. Invalid
  gzip is the same reason. Does not raise.

      iex> {:ok, [row]} = CRAM.Crai.parse("0\\t1\\t8\\t370\\t196\\t125\\n")
      iex> row.alignment_start
      1
      iex> {:ok, [unmapped]} = CRAM.Crai.parse("-1\\t0\\t0\\t0\\t0\\t0\\n")
      iex> unmapped.reference_sequence_id
      nil
      iex> {:error, error} = CRAM.Crai.parse("0\\tnope\\n")
      iex> error.reason
      :bad_header
  """
  @spec parse(binary(), Path.t() | nil) :: {:ok, [t()]} | {:error, Error.t()}
  def parse(bytes, path \\ nil) when is_binary(bytes) do
    with {:ok, text} <- inflate(bytes, path) do
      parse_text(text, path)
    end
  end

  defp inflate(<<0x1F, 0x8B, _rest::binary>> = bytes, path) do
    case Gzip.gunzip(bytes, @max_bytes) do
      {:ok, text} ->
        {:ok, text}

      {:error, :allocation_limit} ->
        {:error,
         Error.new(
           path: path,
           reason: :allocation_limit,
           detail: "CRAI text exceeds the configured maximum",
           data: %{max_bytes: @max_bytes}
         )}

      {:error, :bad_gzip} ->
        {:error, Error.new(path: path, reason: :bad_header, detail: "CRAI gzip is not valid")}
    end
  end

  defp inflate(bytes, path) when byte_size(bytes) > @max_bytes do
    {:error,
     Error.new(
       path: path,
       reason: :allocation_limit,
       detail: "CRAI text exceeds the configured maximum",
       data: %{max_bytes: @max_bytes}
     )}
  end

  defp inflate(bytes, _path), do: {:ok, bytes}

  defp parse_text(text, path) do
    text
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {line, number}, {:ok, acc} ->
      case parse_line(line, path, number) do
        :empty -> {:cont, {:ok, acc}}
        {:ok, record} -> {:cont, {:ok, [record | acc]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, records} -> {:ok, Enum.reverse(records)}
      {:error, error} -> {:error, error}
    end
  end

  defp parse_line(line, path, number) do
    line = String.trim_trailing(line, "\r")

    cond do
      line == "" ->
        :empty

      byte_size(line) > @max_line ->
        {:error,
         Error.new(
           path: path,
           reason: :allocation_limit,
           detail: "CRAI line exceeds the configured maximum",
           data: %{line: number, max_line_bytes: @max_line}
         )}

      true ->
        fields(line, path, number)
    end
  end

  defp fields(line, path, number) do
    case String.split(line, "\t") do
      [seqid, start, span, container, slice, size] ->
        with {:ok, seqid} <- sequence_id(seqid, path, number),
             {:ok, start} <- nonneg(start, "alignment start", path, number),
             {:ok, span} <- nonneg(span, "alignment span", path, number),
             {:ok, container} <- nonneg(container, "container offset", path, number),
             {:ok, slice} <- nonneg(slice, "slice offset", path, number),
             {:ok, size} <- nonneg(size, "slice size", path, number) do
          {:ok,
           %__MODULE__{
             reference_sequence_id: seqid,
             alignment_start: start,
             alignment_span: span,
             container_offset: container,
             slice_offset: slice,
             slice_size: size
           }}
        end

      _other ->
        {:error,
         Error.new(
           path: path,
           reason: :bad_header,
           detail: "CRAI row does not have six columns",
           data: %{line: number}
         )}
    end
  end

  defp sequence_id("-1", _path, _number), do: {:ok, nil}

  defp sequence_id(text, path, number) do
    case Integer.parse(text) do
      {id, ""} when id >= 0 -> {:ok, id}
      _other -> {:error, field_error(path, number, "reference sequence id")}
    end
  end

  defp nonneg(text, label, path, number) do
    case Integer.parse(text) do
      {value, ""} when value >= 0 -> {:ok, value}
      _other -> {:error, field_error(path, number, label)}
    end
  end

  defp field_error(path, number, label) do
    Error.new(
      path: path,
      reason: :bad_header,
      detail: "CRAI #{label} is not an integer",
      data: %{line: number}
    )
  end
end
