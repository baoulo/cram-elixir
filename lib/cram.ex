defmodule CRAM do
  @moduledoc """
  Read CRAM 3.0 and 3.1 container structure from Elixir.

  `open/2`, `info/1`, `header/1`, and `containers/1` walk the file definition,
  the SAM header, and block boundaries. They do not reconstruct alignments.
  `stream/2` decodes records through the pinned noodles-cram NIF.
  `read/2` with `:region` uses the sibling `.crai` file.
  `write/3` returns `reason: :unsupported`.

  Versions other than 3.0 and 3.1 open far enough to report the version.
  Walking their containers returns `reason: :unsupported_version`.
  """

  alias CRAM.Error
  alias CRAM.FileDefinition
  alias CRAM.Handle
  alias CRAM.Header
  alias CRAM.Info
  alias CRAM.Metadata
  alias CRAM.Reader

  @version "0.1.0"

  @typedoc """
  A path, `{:file, path}`, or `{:binary, iodata}`.
  """
  @type source :: Path.t() | {:file, Path.t()} | {:binary, iodata()}

  @doc """
  Library version, the same string as `mix.exs`.

      iex> CRAM.version()
      "0.1.0"
  """
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  Open a local path or an in-memory CRAM binary.

  `source` is a path, `{:file, path}`, or `{:binary, iodata}`.

  Options:

    * `:mode` — `:strict` (default) or `:permissive`
    * `:max_container_bytes` — largest container body that will be read (default 64 MiB)
    * `:max_block_bytes` — largest declared block size that will be accepted (default 64 MiB)
    * `:max_blocks` — largest block count in one container (default 100_000)
    * `:max_landmarks` — largest landmark count in one container (default 100_000)
    * `:max_header_bytes` — largest SAM header that will be inflated (default 16 MiB)
    * `:reference` — a `CRAM.ReferenceProvider` stored for a later decode

  Returns `{:ok, handle}` or `{:error, %CRAM.Error{}}`. A file that does not
  start with `CRAM` is `reason: :bad_magic`. A short definition is
  `reason: :truncated`. Inspection does not call `:reference`.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, info} = CRAM.info(handle)
      iex> info.version
      {3, 0}
      iex> CRAM.close(handle)
      :ok

      iex> {:error, short} = CRAM.open({:binary, "CRAM"})
      iex> short.reason
      :truncated
      iex> {:error, magic} = CRAM.open({:binary, String.duplicate("N", 26)})
      iex> magic.reason
      :bad_magic
  """
  @spec open(source(), keyword()) :: {:ok, Handle.t()} | {:error, Error.t()}
  def open(source, opts \\ []) do
    with {:ok, options} <- CRAM.Options.parse(opts),
         {:ok, opened} <- CRAM.Source.open(source) do
      case FileDefinition.read(opened) do
        {:ok, definition} ->
          Handle.start(opened, definition, options, Keyword.get(opts, :reference))

        {:error, error} ->
          CRAM.Source.close(opened)
          {:error, with_path(error, opened.path)}
      end
    end
  end

  @doc """
  Release the file descriptor held by `handle`.

  Returns `:ok`. A later call returns `{:error, %CRAM.Error{reason: :closed}}`.
  Closing twice is that error, not an exception.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> CRAM.close(handle)
      :ok
      iex> {:error, error} = CRAM.close(handle)
      iex> error.reason
      :closed
  """
  @spec close(Handle.t()) :: :ok | {:error, Error.t()}
  def close(%Handle{} = handle), do: Handle.close(handle)

  @doc """
  Version, file id, container count, and reference names from the SAM header.

  This reads every container header. It does not decode records. CRAM 2.1
  returns `supported: false` and leaves the container fields `nil` instead of
  walking a layout this library does not read.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, info} = CRAM.info(handle)
      iex> info.eof
      true
      iex> info.container_count
      4
      iex> CRAM.close(handle)
      :ok
  """
  @spec info(Handle.t()) :: {:ok, Info.t()} | {:error, Error.t()}
  def info(%Handle{} = handle) do
    with {:ok, state} <- fetch(handle) do
      definition = state.definition
      base = info_base(state, definition)

      if FileDefinition.supported?(definition) do
        summarize(handle, state, base)
      else
        {:ok, %{base | supported: false}}
      end
    end
  end

  @doc """
  Parsed SAM header from the first container.

  Returns `{:ok, %CRAM.Header{}}`. The raw text is kept on the struct.
  CRAM 2.1 returns `{:error, %CRAM.Error{reason: :unsupported_version}}`.
  A header container with no `FILE_HEADER` block is `reason: :bad_header`.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, header} = CRAM.header(handle)
      iex> hd(header.sequences).name
      "sq0"
      iex> CRAM.close(handle)
      :ok
  """
  @spec header(Handle.t()) :: {:ok, Header.t()} | {:error, Error.t()}
  def header(%Handle{} = handle) do
    with {:ok, state} <- fetch(handle),
         :ok <- supported(state),
         {:ok, container, _next, _kind} <- Reader.next(handle, FileDefinition.size()),
         {:ok, text} <- Reader.file_header(container, state.options, state.path) do
      parse_header_text(text)
    end
  end

  @doc """
  `info/1` and `header/1` together.

  Returns `{:ok, %CRAM.Metadata{}}`. When the version is not 3.0 or 3.1,
  `header` is `nil` and `info.supported` is false. Other header failures
  return `{:error, %CRAM.Error{}}`.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, metadata} = CRAM.metadata(handle)
      iex> metadata.info.version
      {3, 0}
      iex> metadata.header.version
      "1.6"
      iex> CRAM.close(handle)
      :ok
  """
  @spec metadata(Handle.t()) :: {:ok, Metadata.t()} | {:error, Error.t()}
  def metadata(%Handle{} = handle) do
    with {:ok, info} <- info(handle) do
      case header(handle) do
        {:ok, header} ->
          {:ok, %Metadata{info: info, header: header}}

        {:error, %Error{reason: :unsupported_version}} ->
          {:ok, %Metadata{info: info, header: nil}}

        {:error, error} ->
          {:error, error}
      end
    end
  end

  @doc """
  Lazy containers, including the EOF container when it is present.

  Returns `{:ok, stream}`. The stream raises `CRAM.Error` if a later
  container is truncated or fails its checksum. The handle stays open;
  call `close/1` when finished. CRAM 2.1 returns
  `{:error, %CRAM.Error{reason: :unsupported_version}}`.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, stream} = CRAM.containers(handle)
      iex> stream |> Enum.map(& &1.eof) |> Enum.count(& &1)
      1
      iex> CRAM.close(handle)
      :ok
  """
  @spec containers(Handle.t()) :: {:ok, Enumerable.t()} | {:error, Error.t()}
  def containers(%Handle{} = handle) do
    with {:ok, state} <- fetch(handle),
         :ok <- supported(state) do
      {:ok, Reader.stream(handle)}
    end
  end

  @doc """
  Small metadata map for a downstream tool.

  Returns `{:ok, map}` with `:format`, `:version`, `:file_id`, `:byte_size`,
  `:container_count`, and `:references`. Each reference is `%{name, length, md5}`.
  The map does not contain sequence bases. Gnosis is not a dependency.
  CRAM 2.1 still returns the map, with an empty reference list.

      iex> {:ok, handle} = CRAM.open("test/fixtures/tiny.cram")
      iex> {:ok, context} = CRAM.export_context(handle)
      iex> context.format
      "CRAM"
      iex> hd(context.references).name
      "sq0"
      iex> CRAM.close(handle)
      :ok
  """
  @spec export_context(Handle.t()) :: {:ok, map()} | {:error, Error.t()}
  def export_context(%Handle{} = handle) do
    with {:ok, metadata} <- metadata(handle) do
      {:ok, context_map(metadata)}
    end
  end

  @doc """
  Lazy alignments from a CRAM 3.0 or 3.1 file.

  Returns `{:ok, stream}` of `%CRAM.Alignment{}`. The native decoder reads at
  most `:batch_size` records per call (default 256, a positive integer).
  Halting the stream sets a cancellation flag checked between records.

  Options:

    * `:batch_size` — records requested from the NIF per call
    * `:limit` — non-negative maximum yielded by the stream
    * `:reference` — provider used instead of the one stored by `open/2`
    * `:region` — `"name:start-end"` (1-based, inclusive) or `:unmapped`
    * `:index` — CRAI path. The default for a file is `path <> ".crai"`

  A missing NIF returns `reason: :native_unavailable`. A bad region string is
  `reason: :invalid_range`. CRAM 2.1 is `reason: :unsupported_version`.
  A missing reference is `reason: :reference_missing`. Inspection does not
  use this function. The stream raises `CRAM.Error` if a later container
  cannot be decoded.

      iex> {:ok, handle} = CRAM.open("test/fixtures/decode/no_ref.cram")
      iex> {:ok, stream} = CRAM.stream(handle, batch_size: 1, limit: 1)
      iex> Enum.map(stream, & &1.qname)
      ["read1"]
      iex> CRAM.close(handle)
      :ok
  """
  @spec stream(Handle.t(), keyword()) :: {:ok, Enumerable.t()} | {:error, Error.t()}
  def stream(%Handle{} = handle, opts \\ []), do: CRAM.Decode.stream(handle, opts)

  @doc """
  Read alignments into a list.

  Accepts the same options as `stream/2`. Returns `{:ok, [%CRAM.Alignment{}]}`.
  A later container that cannot be decoded returns `{:error, %CRAM.Error{}}`
  instead of raising. `:limit` stops after that many records. `:region` is
  `"name:start-end"` or `:unmapped`.

      iex> {:ok, handle} = CRAM.open("test/fixtures/decode/no_ref.cram")
      iex> {:ok, [first | _]} = CRAM.read(handle, limit: 1)
      iex> first.qname
      "read1"
      iex> first.pos
      1
      iex> CRAM.close(handle)
      :ok

      iex> {:ok, handle} = CRAM.open("test/fixtures/regions/sample.cram")
      iex> {:ok, records} = CRAM.read(handle, region: "sq0:1-4")
      iex> Enum.map(records, & &1.qname)
      ["read1"]
      iex> {:error, error} = CRAM.read(handle, region: "sq0")
      iex> error.reason
      :invalid_range
      iex> CRAM.close(handle)
      :ok
  """
  @spec read(Handle.t(), keyword()) :: {:ok, [CRAM.Alignment.t()]} | {:error, Error.t()}
  def read(%Handle{} = handle, opts \\ []), do: CRAM.Decode.read(handle, opts)

  @doc """
  CRAM writing is not implemented.

  `path` is stored on the error. `data` and `opts` are ignored. This function
  does not create a file and does not raise.

      iex> {:error, error} = CRAM.write("out.cram", <<>>, [])
      iex> error.reason
      :unsupported
  """
  @spec write(Path.t(), term(), keyword()) :: {:error, Error.t()}
  def write(path, _data, opts \\ []) do
    _ = opts

    {:error,
     Error.new(path: path, reason: :unsupported, detail: "CRAM writing is not implemented")}
  end

  defp fetch(%Handle{pid: pid}) do
    GenServer.call(pid, :state)
  catch
    :exit, _reason -> {:error, Error.new(reason: :closed, detail: "handle is closed")}
  end

  defp supported(state) do
    if FileDefinition.supported?(state.definition) do
      :ok
    else
      {:error, unsupported(state)}
    end
  end

  defp unsupported(state) do
    {major, minor} = FileDefinition.version(state.definition)

    Error.new(
      path: state.path,
      offset: 0,
      reason: :unsupported_version,
      detail: "only CRAM 3.0 and 3.1 containers are walked",
      data: %{major: major, minor: minor}
    )
  end

  defp info_base(state, definition) do
    %Info{
      version: FileDefinition.version(definition),
      file_id: definition.file_id,
      file_id_text: FileDefinition.display_id(definition),
      path: state.path,
      byte_size: state.source.size,
      supported: true,
      container_count: nil,
      eof: nil,
      block_methods: [],
      reference_sequences: []
    }
  end

  defp summarize(handle, state, base) do
    with {:ok, containers} <- Reader.containers(handle),
         {:ok, sequences} <- sequences_from_first(handle, state, containers) do
      methods =
        containers
        |> Enum.flat_map(& &1.blocks)
        |> Enum.map(& &1.method_name)
        |> Enum.uniq()

      {:ok,
       %{
         base
         | container_count: length(containers),
           eof: Enum.any?(containers, & &1.eof),
           block_methods: methods,
           reference_sequences: sequences
       }}
    end
  end

  defp sequences_from_first(_handle, _state, []), do: {:ok, []}

  defp sequences_from_first(_handle, state, [first | _]) do
    case Reader.file_header(first, state.options, state.path) do
      {:ok, nil} -> {:ok, []}
      {:ok, text} -> sequences_from_text(text, state.path)
      {:error, error} -> {:error, error}
    end
  end

  defp sequences_from_text(text, path) do
    case Header.parse(text) do
      {:ok, header} -> {:ok, Enum.map(header.sequences, &sequence_map/1)}
      {:error, error} -> {:error, with_path(error, path)}
    end
  end

  defp context_map(metadata) do
    %{
      format: "CRAM",
      version: format_version(metadata.info.version),
      file_id: metadata.info.file_id_text,
      byte_size: metadata.info.byte_size,
      container_count: metadata.info.container_count,
      references: reference_maps(metadata.header)
    }
  end

  defp reference_maps(nil), do: []
  defp reference_maps(header), do: Enum.map(header.sequences, &sequence_map/1)

  defp sequence_map(sequence) do
    %{name: sequence.name, length: sequence.length, md5: sequence.md5}
  end

  defp parse_header_text(nil) do
    {:error,
     Error.new(reason: :bad_header, detail: "CRAM header container has no FILE_HEADER block")}
  end

  defp parse_header_text(text) do
    Header.parse(text)
  end

  defp format_version({major, minor}), do: "#{major}.#{minor}"

  defp with_path(%Error{path: nil} = error, path), do: %{error | path: path}
  defp with_path(error, _path), do: error
end
