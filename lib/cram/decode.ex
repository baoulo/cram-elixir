defmodule CRAM.Decode do
  @moduledoc """
  Internal. Turns a handle into alignment batches. Not part of the supported API.
  """

  alias CRAM.Alignment
  alias CRAM.Error
  alias CRAM.FileDefinition
  alias CRAM.Handle

  @default_batch 256

  @doc false
  @spec stream(Handle.t(), keyword()) :: {:ok, Enumerable.t()} | {:error, Error.t()}
  def stream(%Handle{} = handle, opts) do
    with {:ok, state} <- state(handle),
         :ok <- supported(state),
         {:ok, batch_size} <- batch_size(opts),
         {:ok, limit} <- limit(opts),
         {:ok, header} <- CRAM.header(handle),
         {:ok, references} <- references(reference(state, opts), header),
         {:ok, decoder} <- open_decoder(state, references, batch_size, opts) do
      {:ok, enumerable(decoder, limit)}
    end
  end

  @doc false
  @spec read(Handle.t(), keyword()) :: {:ok, [Alignment.t()]} | {:error, Error.t()}
  def read(%Handle{} = handle, opts) do
    with {:ok, stream} <- stream(handle, opts) do
      try do
        {:ok, Enum.to_list(stream)}
      rescue
        error in [Error] ->
          {:error, error}

        ErlangError ->
          {:error, Error.new(reason: :bad_slice, detail: "record decoder stopped")}
      end
    end
  end

  defp state(%Handle{pid: pid}) do
    case GenServer.call(pid, :state) do
      {:ok, state} -> {:ok, state}
      {:error, error} -> {:error, error}
    end
  catch
    :exit, _reason -> {:error, Error.new(reason: :closed, detail: "handle is closed")}
  end

  defp supported(state) do
    if FileDefinition.supported?(state.definition) do
      :ok
    else
      {major, minor} = FileDefinition.version(state.definition)

      {:error,
       Error.new(
         path: state.path,
         reason: :unsupported_version,
         detail: "only CRAM 3.0 and 3.1 records are decoded",
         data: %{major: major, minor: minor}
       )}
    end
  end

  defp batch_size(opts) do
    case Keyword.get(opts, :batch_size, @default_batch) do
      size when is_integer(size) and size > 0 ->
        {:ok, size}

      _other ->
        {:error,
         Error.new(reason: :invalid_range, detail: "batch_size must be a positive integer")}
    end
  end

  defp limit(opts) do
    case Keyword.get(opts, :limit) do
      nil ->
        {:ok, nil}

      value when is_integer(value) and value >= 0 ->
        {:ok, value}

      _other ->
        {:error,
         Error.new(reason: :invalid_range, detail: "limit must be a non-negative integer")}
    end
  end

  defp reference(state, opts) do
    Keyword.get(opts, :reference, state.reference)
  end

  defp references(nil, _header), do: {:ok, []}

  defp references(provider, header) do
    Enum.reduce_while(header.sequences, {:ok, []}, fn sequence, {:ok, acc} ->
      resolve_sequence(provider, sequence, acc)
    end)
  end

  defp resolve_sequence(_provider, %{md5: nil}, acc), do: {:cont, {:ok, acc}}

  defp resolve_sequence(provider, sequence, acc) do
    case CRAM.Reference.fetch(provider, sequence.name, sequence.md5) do
      {:ok, bases} -> {:cont, {:ok, [{sequence.name, sequence.md5, bases} | acc]}}
      {:error, error} -> {:halt, {:error, error}}
    end
  end

  # The loaded NIF replaces these bodies. Calling them directly makes the compiler
  # treat every success clause as dead, so the call goes through an untyped helper.
  defp open_nif(source, references, batch_size) do
    # credo:disable-for-next-line Credo.Check.Refactor.Apply
    apply(CRAM.Native, :open, [source, references, batch_size])
  end

  defp batch_nif(decoder) do
    # credo:disable-for-next-line Credo.Check.Refactor.Apply
    apply(CRAM.Native, :next_batch, [decoder])
  end

  defp open_decoder(state, references, batch_size, opts) do
    case Keyword.get(opts, :region) do
      nil ->
        finish_open(state, open_nif(source_arg(state), references, batch_size))

      region ->
        open_region(state, references, batch_size, opts, region)
    end
  end

  defp open_region(state, references, batch_size, opts, region) do
    with {:ok, spec} <- region_spec(region),
         {:ok, index} <- load_index(state, opts) do
      rows = Enum.map(index, &index_row/1)
      finish_open(state, query_nif(source_arg(state), references, rows, spec, batch_size))
    end
  end

  defp finish_open(_state, {:ok, decoder}), do: {:ok, decoder}

  defp finish_open(state, {:error, reason, detail}) do
    {:error, native_error(state.path, reason, detail)}
  end

  defp query_nif(source, references, index, region, batch_size) do
    # credo:disable-for-next-line Credo.Check.Refactor.Apply
    apply(CRAM.Native, :query, [source, references, index, region, batch_size])
  end

  defp region_spec(:unmapped), do: {:ok, :unmapped}

  defp region_spec(region) when is_binary(region) do
    case Regex.run(~r/\A([^:]+):(\d+)-(\d+)\z/, region) do
      [_, name, start, finish] ->
        region_bounds(name, String.to_integer(start), String.to_integer(finish))

      _other ->
        {:error,
         Error.new(reason: :invalid_range, detail: "region must be name:start-end or :unmapped")}
    end
  end

  defp region_spec(_region) do
    {:error,
     Error.new(reason: :invalid_range, detail: "region must be name:start-end or :unmapped")}
  end

  defp region_bounds(name, start, finish) when start >= 1 and finish >= start do
    {:ok, {:interval, name, start, finish}}
  end

  defp region_bounds(_name, _start, _finish) do
    {:error,
     Error.new(reason: :invalid_range, detail: "region start and end must be 1-based and ordered")}
  end

  defp load_index(state, opts) do
    path = Keyword.get(opts, :index) || sibling_index(state)

    if is_binary(path) do
      CRAM.Crai.read(path)
    else
      {:error,
       Error.new(reason: :index_missing, detail: "CRAI path is not known for this source")}
    end
  end

  defp sibling_index(%{source: %{kind: :file, path: path}}) when is_binary(path),
    do: path <> ".crai"

  defp sibling_index(_state), do: nil

  defp index_row(row) do
    seqid = row.reference_sequence_id || -1

    {seqid, row.alignment_start, row.alignment_span, row.container_offset, row.slice_offset,
     row.slice_size}
  end

  defp source_arg(%{source: %{kind: :file, path: path}}) when is_binary(path), do: {:path, path}

  defp source_arg(%{source: %{kind: :binary, data: data}}) when is_binary(data),
    do: {:binary, data}

  defp enumerable(decoder, limit) do
    stream =
      Stream.resource(
        fn -> decoder end,
        &pull/1,
        fn
          :done -> :ok
          open -> CRAM.Native.cancel(open)
        end
      )

    case limit do
      nil -> stream
      value -> Stream.take(stream, value)
    end
  end

  defp pull(:done), do: {:halt, :done}

  defp pull(decoder) do
    next_batch(decoder)
  rescue
    ErlangError ->
      reraise native_error(nil, :bad_slice, "record decoder stopped"), __STACKTRACE__
  end

  defp next_batch(decoder) do
    case batch_nif(decoder) do
      {:ok, records, :cont} ->
        {Enum.map(records, &alignment/1), decoder}

      {:ok, records, status} when status in [:done, :cancelled] ->
        {Enum.map(records, &alignment/1), :done}

      {:error, reason, detail} ->
        raise native_error(nil, reason, detail)
    end
  end

  defp alignment([qname, flag, rname, pos, mapq, cigar, rnext, pnext, tlen, seq, qual, tags]) do
    %Alignment{
      qname: qname,
      flag: flag,
      rname: rname,
      pos: pos,
      mapq: mapq,
      cigar: cigar,
      rnext: rnext,
      pnext: pnext,
      tlen: tlen,
      seq: seq,
      qual: qual,
      tags: tags
    }
  end

  defp native_error(path, :native_unavailable, _detail) do
    Error.new(
      path: path,
      reason: :native_unavailable,
      detail: "the CRAM decoder library is not loaded"
    )
  end

  defp native_error(path, reason, detail)
       when reason in [:bad_slice, :reference_missing, :io, :invalid_range] do
    Error.new(path: path, reason: reason, detail: detail)
  end

  defp native_error(path, _reason, detail) do
    Error.new(path: path, reason: :bad_slice, detail: detail)
  end
end
