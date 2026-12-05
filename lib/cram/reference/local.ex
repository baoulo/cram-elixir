defmodule CRAM.Reference.Local do
  @moduledoc """
  Reference sequences from a local FASTA file.

  A sibling `.fai` index is used when it contains the requested name. The
  returned bases are checked against `expected_md5` before they leave this
  module. The default maximum sequence size is 64 MiB.
  """

  alias CRAM.Error
  alias CRAM.Reference.MD5

  @behaviour CRAM.ReferenceProvider

  @default_max 64 * 1024 * 1024

  defstruct [:path, :max_sequence_bytes]

  @typedoc """
  A FASTA file used as a reference.

    * `:path` — the FASTA path. A sibling `.fai` is consulted when present
    * `:max_sequence_bytes` — largest sequence that will be returned

      iex> {:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
      iex> local.path
      "tutorials/fixtures/sq0.fa"
  """
  @type t :: %__MODULE__{path: Path.t(), max_sequence_bytes: pos_integer()}

  @doc """
  Read references from `path`.

  `opts` may include `:max_sequence_bytes`, a positive integer. The default
  is 64 MiB. Returns `{:ok, provider}` when `path` is a regular file.
  A missing file is `reason: :reference_missing`. A non-positive cap is
  `reason: :invalid_range`. Does not raise.

      iex> {:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa", max_sequence_bytes: 1024)
      iex> local.max_sequence_bytes
      1024
      iex> {:error, error} = CRAM.Reference.Local.new("test/fixtures/missing.fa")
      iex> error.reason
      :reference_missing
  """
  @spec new(Path.t(), keyword()) :: {:ok, t()} | {:error, Error.t()}
  def new(path, opts \\ []) when is_binary(path) do
    max = Keyword.get(opts, :max_sequence_bytes, @default_max)

    cond do
      not is_integer(max) or max < 1 ->
        {:error,
         Error.new(
           path: path,
           reason: :invalid_range,
           detail: "max_sequence_bytes must be a positive integer"
         )}

      File.regular?(path) ->
        {:ok, %__MODULE__{path: path, max_sequence_bytes: max}}

      true ->
        {:error,
         Error.new(
           path: path,
           reason: :reference_missing,
           detail: "FASTA file is not readable",
           data: %{}
         )}
    end
  end

  @doc """
  Return the bases for `name` when `expected_md5` matches.

  `name` is the FASTA record name. `expected_md5` must be 32 hex digits.
  Returns `{:ok, bases}` after SAM normalization. A missing or empty record
  is `reason: :reference_missing`. A bad or different checksum is
  `reason: :reference_checksum_mismatch`. A sequence above
  `:max_sequence_bytes` is `reason: :allocation_limit`. The error does not
  contain the bases.

      iex> {:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
      iex> CRAM.Reference.Local.fetch(local, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
      {:ok, "TTCACCCA"}
      iex> {:error, error} = CRAM.Reference.Local.fetch(local, "absent", "be19336b7e15968f7ac7dc82493d9cd8")
      iex> error.reason
      :reference_missing
  """
  @impl true
  def fetch(%__MODULE__{} = provider, name, expected_md5) when is_binary(name) do
    with :ok <- known_checksum(name, expected_md5),
         {:ok, raw} <- read_sequence(provider, name),
         sequence = MD5.normalize(raw),
         :ok <- nonempty(name, sequence),
         :ok <- checksum(name, sequence, expected_md5) do
      {:ok, sequence}
    end
  end

  defp known_checksum(name, expected) do
    if MD5.valid_hex?(expected) do
      :ok
    else
      {:error,
       Error.new(
         reason: :reference_checksum_mismatch,
         detail: "reference checksum is not 32 hex digits",
         data: %{name: name, expected_md5: clip(expected)}
       )}
    end
  end

  defp nonempty(name, "") do
    {:error,
     Error.new(
       reason: :reference_missing,
       detail: "reference sequence is empty",
       data: %{name: name}
     )}
  end

  defp nonempty(_name, _sequence), do: :ok

  defp checksum(name, sequence, expected) do
    actual = MD5.hex(sequence)

    if actual == String.downcase(expected) do
      :ok
    else
      {:error,
       Error.new(
         reason: :reference_checksum_mismatch,
         detail: "reference checksum does not match",
         data: %{name: name, expected_md5: String.downcase(expected), actual_md5: actual}
       )}
    end
  end

  defp read_sequence(provider, name) do
    case indexed_read(provider, name) do
      {:ok, raw} -> {:ok, raw}
      :unindexed -> scan(provider, name)
      {:error, error} -> {:error, error}
    end
  end

  defp indexed_read(provider, name) do
    fai = provider.path <> ".fai"

    if File.regular?(fai) do
      read_fai(provider, fai, name)
    else
      :unindexed
    end
  end

  defp read_fai(provider, fai, name) do
    case find_fai(fai, name) do
      nil ->
        :unindexed

      {:ok, entry} ->
        read_indexed(provider, entry, name)

      {:error, error} ->
        {:error, error}
    end
  end

  defp find_fai(fai, name) do
    found =
      fai
      |> File.stream!()
      |> Enum.find_value(:unindexed, &fai_row(&1, fai, name))

    if found == :unindexed, do: nil, else: found
  end

  defp fai_row(line, fai, name) do
    case String.split(String.trim(line), "\t") do
      [^name, length, offset, line_bases, line_width | _] ->
        parse_fai_fields(fai, name, length, offset, line_bases, line_width)

      _ ->
        nil
    end
  end

  defp parse_fai_fields(fai, name, length, offset, line_bases, line_width) do
    with {length, ""} <- Integer.parse(length),
         {offset, ""} <- Integer.parse(offset),
         {line_bases, ""} <- Integer.parse(line_bases),
         {line_width, ""} <- Integer.parse(line_width),
         true <- usable_fai?(length, offset, line_bases, line_width) do
      {:ok, %{length: length, offset: offset, line_bases: line_bases, line_width: line_width}}
    else
      _ ->
        {:error,
         Error.new(
           path: fai,
           reason: :bad_header,
           detail: "FASTA index row is not usable",
           data: %{name: name}
         )}
    end
  end

  defp usable_fai?(length, offset, line_bases, line_width) do
    length >= 0 and offset >= 0 and line_bases > 0 and line_width >= line_bases
  end

  defp read_indexed(provider, entry, name) do
    full = div(entry.length, entry.line_bases)
    remainder = rem(entry.length, entry.line_bases)
    bytes = full * entry.line_width + remainder

    if bytes > provider.max_sequence_bytes do
      {:error, too_large(provider, name)}
    else
      case :file.open(provider.path, [:read, :binary]) do
        {:ok, fd} ->
          try do
            case :file.pread(fd, entry.offset, bytes) do
              {:ok, data} when byte_size(data) == bytes -> {:ok, data}
              _ -> {:error, missing(name)}
            end
          after
            :file.close(fd)
          end

        {:error, _posix} ->
          {:error, missing(name)}
      end
    end
  end

  defp scan(provider, name) do
    provider.path
    |> File.stream!()
    |> Enum.reduce_while(:seek, fn line, state ->
      scan_line(line, state, name, provider.max_sequence_bytes)
    end)
    |> case do
      {:take, iodata, _size} -> {:ok, IO.iodata_to_binary(iodata)}
      :seek -> {:error, missing(name)}
      {:error, error} -> {:error, error}
    end
  end

  defp scan_line(">" <> _rest, {:take, acc, size}, _name, _max) do
    {:halt, {:take, acc, size}}
  end

  defp scan_line(">" <> rest, _state, name, _max) do
    case header_name(rest) do
      ^name -> {:cont, {:take, [], 0}}
      _other -> {:cont, :seek}
    end
  end

  defp scan_line(_line, :seek, _name, _max), do: {:cont, :seek}

  defp scan_line(line, {:take, acc, size}, name, max) do
    chunk = String.trim_trailing(line, "\n")
    next = size + byte_size(chunk)

    if next > max do
      {:halt, {:error, too_large(%{max_sequence_bytes: max}, name)}}
    else
      {:cont, {:take, [acc, chunk], next}}
    end
  end

  defp header_name(rest) do
    rest
    |> String.trim()
    |> String.split(~r/[[:space:]]/, parts: 2)
    |> hd()
  end

  defp missing(name) do
    Error.new(
      reason: :reference_missing,
      detail: "reference sequence was not found",
      data: %{name: name}
    )
  end

  defp too_large(provider, name) do
    Error.new(
      reason: :allocation_limit,
      detail: "reference sequence exceeds the configured maximum",
      data: %{name: name, max_sequence_bytes: provider.max_sequence_bytes}
    )
  end

  defp clip(md5) when is_binary(md5) and byte_size(md5) <= 64, do: md5
  defp clip(_md5), do: nil
end
