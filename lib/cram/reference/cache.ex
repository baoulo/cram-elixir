defmodule CRAM.Reference.Cache do
  @moduledoc """
  Checksum-addressed cache in a directory the caller created.

  Files are named with the 32-digit MD5. A cache hit is hashed again before
  the bases are returned. Sequence bytes are not written into errors.
  """

  alias CRAM.Error
  alias CRAM.Reference
  alias CRAM.Reference.MD5

  @behaviour CRAM.ReferenceProvider

  defstruct [:directory, :upstream]

  @typedoc """
  A checksum-named cache in front of another provider.

    * `:directory` — an existing directory. Files are named by the MD5
    * `:upstream` — a `CRAM.ReferenceProvider` consulted on a miss

      iex> {:ok, cache} = CRAM.Reference.Cache.new(System.tmp_dir!(), :unused)
      iex> cache.directory == System.tmp_dir!()
      true
  """
  @type t :: %__MODULE__{directory: Path.t(), upstream: term()}

  @doc """
  Cache accepted sequences in `directory`, which the caller must create.

  `upstream` is any `CRAM.ReferenceProvider`. Returns `{:ok, cache}` when
  `directory` exists. A missing directory is `reason: :reference_missing`.
  Does not raise and does not create the directory.

      iex> {:ok, cache} = CRAM.Reference.Cache.new(System.tmp_dir!(), :unused)
      iex> is_binary(cache.directory)
      true
      iex> {:error, error} = CRAM.Reference.Cache.new("test/fixtures/missing-cache", :unused)
      iex> error.reason
      :reference_missing
  """
  @spec new(Path.t(), term()) :: {:ok, t()} | {:error, Error.t()}
  def new(directory, upstream) when is_binary(directory) do
    if File.dir?(directory) do
      {:ok, %__MODULE__{directory: directory, upstream: upstream}}
    else
      {:error,
       Error.new(
         path: directory,
         reason: :reference_missing,
         detail: "reference cache directory is missing"
       )}
    end
  end

  @doc """
  Return `name` from the cache, or from `upstream` on a miss.

  `expected_md5` must be 32 hex digits and is the cache filename. A hit is
  hashed again before it is returned. A checksum that is not 32 hex digits
  is `reason: :reference_checksum_mismatch` and is not used as a path.
  Upstream errors pass through. Bases are not written into the error.

      iex> dir = Path.join(System.tmp_dir!(), "cram-doctest-\#{System.unique_integer([:positive])}")
      iex> File.mkdir_p!(dir)
      :ok
      iex> {:ok, local} = CRAM.Reference.Local.new("tutorials/fixtures/sq0.fa")
      iex> {:ok, cache} = CRAM.Reference.Cache.new(dir, local)
      iex> CRAM.Reference.Cache.fetch(cache, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
      {:ok, "TTCACCCA"}
      iex> File.rm_rf!(dir) && :ok
      :ok
  """
  @impl true
  def fetch(%__MODULE__{} = cache, name, expected_md5) do
    with :ok <- hex_checksum(name, expected_md5) do
      path = Path.join(cache.directory, String.downcase(expected_md5))

      case File.read(path) do
        {:ok, cached} -> recheck(name, cached, expected_md5)
        {:error, :enoent} -> miss(cache, name, expected_md5, path)
        {:error, _posix} -> miss(cache, name, expected_md5, path)
      end
    end
  end

  defp miss(cache, name, expected_md5, path) do
    with {:ok, sequence} <- Reference.fetch(cache.upstream, name, expected_md5),
         :ok <- write_atomically(path, sequence) do
      {:ok, sequence}
    end
  end

  defp recheck(name, sequence, expected_md5) do
    actual = MD5.hex(sequence)

    if actual == String.downcase(expected_md5) do
      {:ok, sequence}
    else
      {:error,
       Error.new(
         reason: :reference_checksum_mismatch,
         detail: "cached reference does not match its checksum",
         data: %{name: name, expected_md5: String.downcase(expected_md5), actual_md5: actual}
       )}
    end
  end

  defp write_atomically(path, sequence) do
    tmp = path <> ".tmp"

    case File.write(tmp, sequence) do
      :ok ->
        case File.rename(tmp, path) do
          :ok -> :ok
          {:error, _posix} -> {:error, cache_io()}
        end

      {:error, _posix} ->
        {:error, cache_io()}
    end
  end

  defp hex_checksum(name, expected) do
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

  defp cache_io do
    Error.new(reason: :io, detail: "reference cache could not be written")
  end

  defp clip(md5) when is_binary(md5) and byte_size(md5) <= 64, do: md5
  defp clip(_md5), do: nil
end
