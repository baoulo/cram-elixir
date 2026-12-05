defmodule CRAM.Reader do
  @moduledoc """
  Internal. Walks container and block bytes. Not part of the supported API.
  """

  alias CRAM.Block
  alias CRAM.Container
  alias CRAM.Cursor
  alias CRAM.Error
  alias CRAM.FileDefinition
  alias CRAM.Gzip
  alias CRAM.SliceHeader

  @doc false
  @spec next(CRAM.Handle.t(), non_neg_integer()) ::
          {:ok, Container.t(), non_neg_integer(), :cont | :eof} | {:error, Error.t()}
  def next(handle, offset) do
    state = CRAM.Handle.state!(handle)

    if FileDefinition.supported?(state.definition) do
      cursor = cursor(handle, state, offset)

      with {:ok, container, cursor} <- read_container(cursor, state.options) do
        {:ok, container, Cursor.offset(cursor), eof_kind(container)}
      end
    else
      {:error, unsupported_version(state)}
    end
  end

  @doc false
  @spec containers(CRAM.Handle.t()) :: {:ok, [Container.t()]} | {:error, Error.t()}
  def containers(handle) do
    state = CRAM.Handle.state!(handle)

    if FileDefinition.supported?(state.definition) do
      walk(handle, state, FileDefinition.size(), [])
    else
      {:error, unsupported_version(state)}
    end
  end

  @doc false
  @spec stream(CRAM.Handle.t()) :: Enumerable.t()
  def stream(handle) do
    Stream.resource(
      fn -> FileDefinition.size() end,
      fn
        :done ->
          {:halt, :done}

        offset ->
          case next(handle, offset) do
            {:ok, container, _next_offset, :eof} -> {[container], :done}
            {:ok, container, next_offset, :cont} -> {[container], next_offset}
            {:error, error} -> raise error
          end
      end,
      fn _ -> :ok end
    )
  end

  @doc false
  @spec file_header(Container.t(), map(), Path.t() | nil) ::
          {:ok, binary() | nil} | {:error, Error.t()}
  def file_header(%Container{blocks: blocks}, opts, path) do
    case Enum.find(blocks, &(&1.content_type_name == :file_header)) do
      nil -> {:ok, nil}
      block -> decode_file_header(block, opts, path)
    end
  end

  defp cursor(handle, state, offset) do
    Cursor.new(&CRAM.Handle.read(handle, &1, &2),
      position: offset,
      max_read: state.options.max_container_bytes,
      path: state.path
    )
  end

  defp eof_kind(%Container{eof: true}), do: :eof
  defp eof_kind(%Container{}), do: :cont

  defp walk(handle, state, offset, acc) do
    if offset >= state.source.size do
      missing_eof(state, acc)
    else
      case next(handle, offset) do
        {:ok, container, _next_offset, :eof} ->
          {:ok, Enum.reverse([container | acc])}

        {:ok, container, next_offset, :cont} ->
          walk(handle, state, next_offset, [container | acc])

        {:error, error} ->
          {:error, error}
      end
    end
  end

  defp missing_eof(state, _acc), do: {:error, eof_error(state)}

  defp eof_error(state) do
    Error.new(
      path: state.path,
      offset: state.source.size,
      reason: :truncated,
      detail: "missing CRAM EOF container"
    )
  end

  defp read_container(cursor, opts) do
    start = Cursor.offset(cursor)

    with {:ok, <<length::little-signed-32>>, cursor} <- Cursor.take(cursor, 4),
         :ok <- accept_length(length, opts, start, cursor.path),
         {:ok, fields, cursor} <- header_fields(cursor, opts),
         crc_at = Cursor.offset(cursor),
         {:ok, <<stored::little-unsigned-32>>, cursor} <- Cursor.take(cursor, 4),
         :ok <- accept_crc(cursor, start, crc_at - start, stored),
         {:ok, body, cursor} <- Cursor.take(cursor, length),
         {:ok, blocks, warnings, padding} <-
           parse_blocks(body, crc_at + 4, fields.block_count, opts, cursor.path) do
      {:ok, container(start, length, fields, stored, blocks, padding, warnings), cursor}
    end
  end

  defp container(start, length, fields, crc, blocks, padding, warnings) do
    %Container{
      offset: start,
      length: length,
      reference_sequence_id: fields.ref_id,
      alignment_start: fields.alignment_start,
      alignment_span: fields.span,
      record_count: fields.records,
      record_counter: fields.counter,
      bases: fields.bases,
      block_count: fields.block_count,
      landmarks: fields.landmarks,
      crc32: crc,
      crc32_ok: true,
      blocks: blocks,
      padding: padding,
      eof: Container.eof?(fields.ref_id, fields.alignment_start, fields.records),
      warnings: warnings
    }
  end

  defp accept_length(length, _opts, offset, path) when length < 0 do
    {:error,
     Error.new(
       path: path,
       offset: offset,
       reason: :bad_header,
       detail: "container length is negative"
     )}
  end

  defp accept_length(length, opts, offset, path) when length > opts.max_container_bytes do
    {:error,
     Error.new(
       path: path,
       offset: offset,
       reason: :allocation_limit,
       detail: "container length exceeds the configured maximum",
       data: %{length: length, max_container_bytes: opts.max_container_bytes}
     )}
  end

  defp accept_length(_length, _opts, _offset, _path), do: :ok

  defp header_fields(cursor, opts) do
    with {:ok, ref_id, cursor} <- Cursor.take_itf8(cursor),
         {:ok, alignment_start, cursor} <- Cursor.take_itf8(cursor),
         {:ok, span, cursor} <- Cursor.take_itf8(cursor),
         {:ok, records, cursor} <- non_negative(cursor, Cursor.take_itf8(cursor), "record count"),
         {:ok, counter, cursor} <-
           non_negative(cursor, Cursor.take_ltf8(cursor), "record counter"),
         {:ok, bases, cursor} <- non_negative(cursor, Cursor.take_ltf8(cursor), "base count"),
         {:ok, block_count, cursor} <-
           non_negative(cursor, Cursor.take_itf8(cursor), "block count"),
         :ok <- cap(block_count, opts.max_blocks, cursor, "block count"),
         {:ok, landmarks, cursor} <- landmarks(cursor, opts) do
      fields = %{
        ref_id: ref_id,
        alignment_start: alignment_start,
        span: span,
        records: records,
        counter: counter,
        bases: bases,
        block_count: block_count,
        landmarks: landmarks
      }

      {:ok, fields, cursor}
    end
  end

  defp landmarks(cursor, opts) do
    with {:ok, count, cursor} <- non_negative(cursor, Cursor.take_itf8(cursor), "landmark count"),
         :ok <- cap(count, opts.max_landmarks, cursor, "landmark count") do
      take_landmarks(cursor, count, [])
    end
  end

  defp take_landmarks(cursor, 0, acc), do: {:ok, Enum.reverse(acc), cursor}

  defp take_landmarks(cursor, count, acc) do
    with {:ok, value, cursor} <- non_negative(cursor, Cursor.take_itf8(cursor), "landmark") do
      take_landmarks(cursor, count - 1, [value | acc])
    end
  end

  defp non_negative(_before, {:ok, value, cursor}, _label) when value >= 0,
    do: {:ok, value, cursor}

  defp non_negative(before, {:ok, _value, _cursor}, label) do
    {:error,
     Error.new(
       path: before.path,
       offset: Cursor.offset(before),
       reason: :bad_header,
       detail: label <> " is negative"
     )}
  end

  defp non_negative(_before, {:error, _} = error, _label), do: error

  defp cap(count, max, cursor, label) when count > max do
    {:error,
     Error.new(
       path: cursor.path,
       offset: Cursor.offset(cursor),
       reason: :allocation_limit,
       detail: label <> " exceeds the configured maximum",
       data: %{count: count, max: max}
     )}
  end

  defp cap(_count, _max, _cursor, _label), do: :ok

  defp accept_crc(cursor, start, size, stored) do
    case cursor.read.(start, size) do
      {:ok, bytes} ->
        actual = :erlang.crc32(bytes)

        if actual == stored do
          :ok
        else
          {:error,
           Error.new(
             path: cursor.path,
             offset: start,
             reason: :bad_crc,
             detail: "container header CRC32 does not match",
             data: %{expected: stored, actual: actual}
           )}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp parse_blocks(body, origin, count, opts, path) do
    parse_block_loop(body, origin, count, opts, path, [], [])
  end

  defp parse_block_loop(rest, _origin, 0, _opts, _path, acc, warnings) do
    {:ok, Enum.reverse(acc), Enum.reverse(warnings), byte_size(rest)}
  end

  defp parse_block_loop(<<>>, origin, _count, _opts, path, _acc, _warnings) do
    {:error,
     Error.new(
       path: path,
       offset: origin,
       reason: :truncated,
       detail: "container ended before all blocks"
     )}
  end

  defp parse_block_loop(rest, origin, count, opts, path, acc, warnings) do
    before = byte_size(rest)

    with {:ok, block, rest, warnings} <- one_block(rest, origin, opts, path, warnings) do
      parse_block_loop(
        rest,
        origin + (before - byte_size(rest)),
        count - 1,
        opts,
        path,
        [block | acc],
        warnings
      )
    end
  end

  defp one_block(slice, offset, opts, path, warnings) do
    with {:ok, method, slice1} <- take_byte(slice, offset, path),
         {:ok, content_type, slice2} <- take_byte(slice1, offset, path),
         {:ok, content_id, slice3} <- take_itf8(slice2, offset, path),
         {:ok, compressed, slice4} <- take_nonneg(slice3, offset, path, "compressed size"),
         {:ok, raw, slice5} <- take_nonneg(slice4, offset, path, "raw size"),
         :ok <- size_cap(compressed, raw, opts, offset, path),
         {:ok, warnings} <- note_method(method, opts, offset, path, warnings),
         :ok <- payload_fits(slice5, compressed, offset, path) do
      assemble_block(slice, slice5, %{
        compressed: compressed,
        raw: raw,
        method: method,
        content_type: content_type,
        content_id: content_id,
        opts: opts,
        offset: offset,
        path: path,
        warnings: warnings
      })
    end
  end

  defp assemble_block(slice, after_sizes, fields) do
    %{
      compressed: compressed,
      raw: raw,
      method: method,
      content_type: content_type,
      content_id: content_id,
      opts: opts,
      offset: offset,
      path: path,
      warnings: warnings
    } = fields

    header_and_data = byte_size(slice) - byte_size(after_sizes) + compressed
    <<covered::binary-size(^header_and_data), crc::little-unsigned-32, rest::binary>> = slice
    actual = :erlang.crc32(covered)

    case note_crc(actual, crc, opts, offset, path, warnings) do
      {:ok, warnings} ->
        data = binary_part(covered, header_and_data - compressed, compressed)

        block = %Block{
          offset: offset,
          method: method,
          method_name: Block.method_name(method),
          content_type: content_type,
          content_type_name: Block.content_type_name(content_type),
          content_id: content_id,
          compressed_size: compressed,
          raw_size: raw,
          crc32: crc,
          crc32_ok: actual == crc,
          data: data
        }

        case attach_slice(block) do
          {:ok, block} ->
            {:ok, block, rest, warnings}

          {:error, error} ->
            slice_error(error, opts, offset, rest, warnings, block)
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp attach_slice(%Block{content_type_name: :slice_header, method_name: :raw} = block) do
    case SliceHeader.parse(block.data) do
      {:ok, slice} -> {:ok, %{block | slice: slice}}
      {:error, error} -> {:error, error}
    end
  end

  defp attach_slice(block), do: {:ok, block}

  defp slice_error(_error, %{mode: :permissive}, offset, rest, warnings, block) do
    {:ok, %{block | slice: nil}, rest, warnings ++ [%{reason: :bad_slice_header, offset: offset}]}
  end

  defp slice_error(error, _opts, offset, _rest, _warnings, _block) do
    offset = if is_nil(error.offset), do: offset, else: error.offset
    {:error, %{error | offset: offset}}
  end

  defp take_byte(<<byte, rest::binary>>, _offset, _path), do: {:ok, byte, rest}

  defp take_byte(<<>>, offset, path) do
    {:error,
     Error.new(path: path, offset: offset, reason: :truncated, detail: "block header ended early")}
  end

  defp take_itf8(slice, offset, path) do
    case CRAM.Itf8.decode(slice) do
      {:ok, value, rest} ->
        {:ok, value, rest}

      {:error, :truncated} ->
        {:error,
         Error.new(
           path: path,
           offset: offset,
           reason: :truncated,
           detail: "block integer ended early"
         )}
    end
  end

  defp take_nonneg(slice, offset, path, label) do
    case take_itf8(slice, offset, path) do
      {:ok, value, rest} when value >= 0 ->
        {:ok, value, rest}

      {:ok, _neg, _rest} ->
        {:error,
         Error.new(
           path: path,
           offset: offset,
           reason: :bad_header,
           detail: label <> " is negative"
         )}

      {:error, error} ->
        {:error, error}
    end
  end

  defp size_cap(compressed, raw, opts, offset, path) do
    if compressed > opts.max_block_bytes or raw > opts.max_block_bytes do
      {:error,
       Error.new(
         path: path,
         offset: offset,
         reason: :allocation_limit,
         detail: "block size exceeds the configured maximum",
         data: %{
           compressed_size: compressed,
           raw_size: raw,
           max_block_bytes: opts.max_block_bytes
         }
       )}
    else
      :ok
    end
  end

  defp note_method(method, %{mode: :strict}, offset, path, warnings) do
    if Block.known_method?(method) do
      {:ok, warnings}
    else
      {:error,
       Error.new(
         path: path,
         offset: offset,
         reason: :unsupported_codec,
         detail: "block compression method is not recognized",
         data: %{method: method}
       )}
    end
  end

  defp note_method(method, _opts, offset, _path, warnings) do
    if Block.known_method?(method) do
      {:ok, warnings}
    else
      {:ok, warnings ++ [%{reason: :unknown_method, offset: offset, method: method}]}
    end
  end

  defp payload_fits(slice, compressed, offset, path) do
    if byte_size(slice) >= compressed + 4 do
      :ok
    else
      {:error,
       Error.new(
         path: path,
         offset: offset,
         reason: :truncated,
         detail: "block payload ended early"
       )}
    end
  end

  defp note_crc(actual, stored, %{mode: :strict}, offset, path, _warnings)
       when actual != stored do
    {:error,
     Error.new(
       path: path,
       offset: offset,
       reason: :bad_crc,
       detail: "block CRC32 does not match",
       data: %{expected: stored, actual: actual}
     )}
  end

  defp note_crc(actual, stored, _opts, offset, _path, warnings) when actual != stored do
    {:ok, warnings ++ [%{reason: :bad_crc, offset: offset, expected: stored, actual: actual}]}
  end

  defp note_crc(_actual, _stored, _opts, _offset, _path, warnings), do: {:ok, warnings}

  defp decode_file_header(block, opts, path) do
    with :ok <- header_method(block, path),
         :ok <- header_size(block, opts, path),
         {:ok, payload} <- inflate_header(block, opts) do
      header_text(payload, opts, path, block.offset)
    end
  end

  defp header_method(%Block{method_name: name}, _path) when name in [:raw, :gzip], do: :ok

  defp header_method(block, path) do
    {:error,
     Error.new(
       path: path,
       offset: block.offset,
       reason: :unsupported_codec,
       detail: "SAM header block must be raw or gzip",
       data: %{method: block.method}
     )}
  end

  defp header_size(block, opts, path) do
    if block.raw_size > opts.max_header_bytes do
      {:error,
       Error.new(
         path: path,
         offset: block.offset,
         reason: :allocation_limit,
         detail: "SAM header block exceeds the configured maximum",
         data: %{raw_size: block.raw_size, max_header_bytes: opts.max_header_bytes}
       )}
    else
      :ok
    end
  end

  defp inflate_header(%Block{method_name: :raw, data: data}, _opts), do: {:ok, data}

  defp inflate_header(%Block{method_name: :gzip, data: data, offset: offset}, opts) do
    case Gzip.gunzip(data, opts.max_header_bytes) do
      {:ok, plain} ->
        {:ok, plain}

      {:error, :allocation_limit} ->
        {:error,
         Error.new(
           offset: offset,
           reason: :allocation_limit,
           detail: "inflated SAM header exceeds the configured maximum"
         )}

      {:error, :bad_gzip} ->
        {:error,
         Error.new(
           offset: offset,
           reason: :bad_gzip,
           detail: "SAM header gzip payload is not valid"
         )}
    end
  end

  defp header_text(<<length::little-signed-32, rest::binary>>, opts, path, offset)
       when length >= 0 do
    cond do
      length > opts.max_header_bytes ->
        {:error,
         Error.new(
           path: path,
           offset: offset,
           reason: :allocation_limit,
           detail: "SAM header text length exceeds the configured maximum",
           data: %{length: length, max_header_bytes: opts.max_header_bytes}
         )}

      byte_size(rest) < length ->
        {:error,
         Error.new(
           path: path,
           offset: offset,
           reason: :truncated,
           detail: "SAM header text is short"
         )}

      true ->
        <<text::binary-size(^length), _padding::binary>> = rest
        {:ok, text}
    end
  end

  defp header_text(_payload, _opts, path, offset) do
    {:error,
     Error.new(
       path: path,
       offset: offset,
       reason: :truncated,
       detail: "SAM header block is short"
     )}
  end

  defp unsupported_version(state) do
    {major, minor} = FileDefinition.version(state.definition)

    Error.new(
      path: state.path,
      offset: 0,
      reason: :unsupported_version,
      detail: "only CRAM 3.0 and 3.1 containers are walked",
      data: %{major: major, minor: minor}
    )
  end
end
