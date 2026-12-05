defmodule CRAM.Source do
  @moduledoc """
  Bounded reader over a local file or an in-memory binary.

  Reads that ask for more than `max_bytes` fail with
  `reason: :allocation_limit` before any bytes are copied into a new binary
  of that size. Reads past the end fail with `reason: :truncated`.

  File sources hold an open file descriptor. Call `close/1` when finished.
  The struct does not print file bytes.
  """

  @enforce_keys [:kind, :size]
  defstruct [:kind, :path, :data, :fd, :size, closed: false]

  @default_max_bytes 16 * 1024 * 1024

  @typedoc """
  An open byte source.

    * `:kind` — `:file` or `:binary`
    * `:path` — filesystem path for a file, otherwise `nil`
    * `:data` — the bytes of a binary source, otherwise `nil`
    * `:fd` — file descriptor, or `nil` after close and for a binary
    * `:size` — byte length
    * `:closed` — true after `close/1`

      iex> {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
      iex> source.kind
      :binary
  """
  @type t :: %__MODULE__{
          kind: :file | :binary,
          path: Path.t() | nil,
          data: binary() | nil,
          fd: :file.fd() | nil,
          size: non_neg_integer(),
          closed: boolean()
        }

  @doc """
  Open a local file or an in-memory binary.

  `source` is a path, `{:file, path}`, or `{:binary, iodata}`. Returns
  `{:ok, source}`. A missing file is `{:error, %CRAM.Error{reason: :io}}`.
  This function does not raise.

      iex> {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
      iex> CRAM.Source.size(source)
      4
  """
  @spec open(Path.t() | {:file, Path.t()} | {:binary, iodata()}) ::
          {:ok, t()} | {:error, CRAM.Error.t()}
  def open(path) when is_binary(path), do: open({:file, path})

  def open({:file, path}) when is_binary(path) do
    case :file.open(path, [:read, :binary]) do
      {:ok, fd} ->
        case :file.position(fd, :eof) do
          {:ok, size} ->
            :file.position(fd, :bof)
            {:ok, %__MODULE__{kind: :file, path: path, fd: fd, size: size}}

          {:error, posix} ->
            :file.close(fd)
            {:error, io_error(path, posix)}
        end

      {:error, posix} ->
        {:error, io_error(path, posix)}
    end
  end

  def open({:binary, iodata}) do
    data = IO.iodata_to_binary(iodata)
    {:ok, %__MODULE__{kind: :binary, data: data, size: byte_size(data)}}
  end

  @doc """
  Read `length` bytes at `offset`.

  `max_bytes` defaults to 16 MiB and is optional. All three numbers must be
  non-negative integers. Returns `{:ok, binary}` or `{:error, %CRAM.Error{}}`.

    * `reason: :allocation_limit` — `length` is above `max_bytes`. Nothing of that size is allocated
    * `reason: :truncated` — the span passes the end of the source
    * `reason: :invalid_range` — an argument is negative or not an integer
    * `reason: :closed` — `close/1` was already called
    * `reason: :io` — the file read failed

  ```elixir
  iex> {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
  iex> CRAM.Source.read(source, 0, 4)
  {:ok, "CRAM"}
  iex> {:error, error} = CRAM.Source.read(source, 0, 3, 2)
  iex> error.reason
  :allocation_limit
  iex> {:ok, closed} = CRAM.Source.close(source)
  iex> {:error, closed_error} = CRAM.Source.read(closed, 0, 1)
  iex> closed_error.reason
  :closed
  ```
  """
  @spec read(t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, binary()} | {:error, CRAM.Error.t()}
  def read(source, offset, length, max_bytes \\ @default_max_bytes)

  def read(%__MODULE__{closed: true} = source, offset, _length, _max_bytes) do
    {:error,
     CRAM.Error.new(
       path: source.path,
       offset: normalize_offset(offset),
       reason: :closed,
       detail: "source is closed"
     )}
  end

  def read(%__MODULE__{} = source, offset, length, max_bytes) do
    cond do
      not valid_span?(offset, length, max_bytes) ->
        {:error,
         CRAM.Error.new(
           path: source.path,
           offset: normalize_offset(offset),
           reason: :invalid_range,
           detail: "offset, length, and max_bytes must be non-negative integers"
         )}

      length > max_bytes ->
        {:error,
         CRAM.Error.new(
           path: source.path,
           offset: offset,
           reason: :allocation_limit,
           detail: "read exceeds the configured maximum",
           data: %{requested: length, max_bytes: max_bytes}
         )}

      offset > source.size or offset + length > source.size ->
        {:error,
         CRAM.Error.new(
           path: source.path,
           offset: offset,
           reason: :truncated,
           detail: "read extends past the end of the source",
           data: %{length: length, size: source.size}
         )}

      true ->
        fetch(source, offset, length)
    end
  end

  @doc """
  Close a file source and return the closed struct.

  Returns `{:ok, source}`. Closing a binary source marks it closed and does
  not free a descriptor. Closing again returns the same shape and does not
  raise. Later `read/4` calls on the returned struct fail with `reason: :closed`.

      iex> {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
      iex> {:ok, closed} = CRAM.Source.close(source)
      iex> closed.closed
      true
  """
  @spec close(t()) :: {:ok, t()}
  def close(%__MODULE__{kind: :file, fd: fd, closed: false} = source) when not is_nil(fd) do
    _ = :file.close(fd)
    {:ok, %{source | fd: nil, closed: true}}
  end

  def close(%__MODULE__{} = source), do: {:ok, %{source | closed: true}}

  @doc """
  Byte length of the source.

  This does not read the bytes and does not change when the source is closed.

      iex> {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
      iex> CRAM.Source.size(source)
      4
  """
  @spec size(t()) :: non_neg_integer()
  def size(%__MODULE__{size: size}), do: size

  defp fetch(%__MODULE__{kind: :binary, data: data}, offset, length) do
    {:ok, binary_part(data, offset, length)}
  end

  defp fetch(%__MODULE__{kind: :file, fd: fd, path: path}, offset, length) do
    case :file.pread(fd, offset, length) do
      {:ok, chunk} when byte_size(chunk) == length ->
        {:ok, chunk}

      {:ok, _short} ->
        {:error,
         CRAM.Error.new(
           path: path,
           offset: offset,
           reason: :truncated,
           detail: "file returned fewer bytes than requested"
         )}

      :eof ->
        {:error,
         CRAM.Error.new(path: path, offset: offset, reason: :truncated, detail: "file ended")}

      {:error, posix} ->
        {:error, io_error(path, posix, offset)}
    end
  end

  defp valid_span?(offset, length, max_bytes) do
    is_integer(offset) and offset >= 0 and is_integer(length) and length >= 0 and
      is_integer(max_bytes) and max_bytes >= 0
  end

  defp normalize_offset(offset) when is_integer(offset) and offset >= 0, do: offset
  defp normalize_offset(_offset), do: nil

  defp io_error(path, posix, offset \\ 0) do
    CRAM.Error.new(
      path: path,
      offset: offset,
      reason: :io,
      detail: "file operation failed",
      data: %{posix: posix}
    )
  end

  defimpl Inspect do
    def inspect(source, _opts) do
      "#CRAM.Source<#{source.kind} size=#{source.size} path=#{inspect(source.path)} closed=#{source.closed}>"
    end
  end
end
