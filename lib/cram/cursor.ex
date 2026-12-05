defmodule CRAM.Cursor do
  @moduledoc """
  Internal. Buffered reader over a byte source. Not part of the supported API.
  """

  # Buffered reader over a `read.(offset, length) :: {:ok, binary} | {:error, error}`
  # function. A request larger than `max_read` fails before the function is called.

  defstruct [:read, :position, :buffer, :max_read, :path]

  @type t :: %__MODULE__{
          read: (non_neg_integer(), non_neg_integer() -> {:ok, binary()} | {:error, term()}),
          position: non_neg_integer(),
          buffer: binary(),
          max_read: non_neg_integer(),
          path: Path.t() | nil
        }

  @doc false
  def new(read, opts) when is_function(read, 2) do
    position = Keyword.get(opts, :position, 0)

    %__MODULE__{
      read: read,
      position: position,
      buffer: <<>>,
      max_read: Keyword.fetch!(opts, :max_read),
      path: Keyword.get(opts, :path)
    }
  end

  @doc false
  def offset(%__MODULE__{position: position, buffer: buffer}) do
    position - byte_size(buffer)
  end

  @doc false
  def take(%__MODULE__{} = cursor, n) when is_integer(n) and n >= 0 and n <= cursor.max_read do
    with {:ok, cursor} <- fill(cursor, n) do
      <<chunk::binary-size(^n), rest::binary>> = cursor.buffer
      {:ok, chunk, %{cursor | buffer: rest}}
    end
  end

  def take(%__MODULE__{} = cursor, n) when is_integer(n) and n > cursor.max_read do
    {:error, limit_error(cursor, n)}
  end

  def take(%__MODULE__{} = cursor, _n) do
    {:error,
     CRAM.Error.new(
       path: cursor.path,
       offset: offset(cursor),
       reason: :invalid_range,
       detail: "negative read"
     )}
  end

  @doc false
  def take_itf8(cursor), do: take_varint(cursor, &CRAM.Itf8.decode/1, &itf8_extra/1)

  @doc false
  def take_ltf8(cursor), do: take_varint(cursor, &CRAM.Ltf8.decode/1, &ltf8_extra/1)

  defp take_varint(cursor, decode, extra) do
    start = offset(cursor)

    with {:ok, <<prefix>>, cursor} <- take(cursor, 1),
         {:ok, nbytes} <- extra.(prefix),
         {:ok, rest, cursor} <- take(cursor, nbytes),
         {:ok, value, <<>>} <- decode.(<<prefix, rest::binary>>) do
      {:ok, value, cursor}
    else
      {:error, %CRAM.Error{} = error} ->
        offset = if is_nil(error.offset), do: start, else: error.offset
        {:error, %{error | offset: offset}}

      {:error, :truncated} ->
        {:error, truncated(cursor, start)}

      {:ok, _value, _rest} ->
        {:error, truncated(cursor, start)}
    end
  end

  defp fill(%{buffer: buffer} = cursor, n) when byte_size(buffer) >= n, do: {:ok, cursor}

  defp fill(cursor, n) do
    need = n - byte_size(cursor.buffer)

    case cursor.read.(cursor.position, need) do
      {:ok, chunk} when byte_size(chunk) == need ->
        {:ok,
         %{cursor | buffer: cursor.buffer <> chunk, position: cursor.position + byte_size(chunk)}}

      {:ok, _short} ->
        {:error, truncated(cursor, offset(cursor))}

      {:error, %CRAM.Error{reason: :truncated} = error} ->
        {:error,
         %{error | offset: cursor.position, detail: "read extends past the end of the source"}}

      {:error, error} ->
        {:error, error}
    end
  end

  defp itf8_extra(byte) when byte < 0x80, do: {:ok, 0}
  defp itf8_extra(byte) when byte < 0xC0, do: {:ok, 1}
  defp itf8_extra(byte) when byte < 0xE0, do: {:ok, 2}
  defp itf8_extra(byte) when byte < 0xF0, do: {:ok, 3}
  defp itf8_extra(_byte), do: {:ok, 4}

  defp ltf8_extra(byte) when byte < 0x80, do: {:ok, 0}
  defp ltf8_extra(byte) when byte < 0xC0, do: {:ok, 1}
  defp ltf8_extra(byte) when byte < 0xE0, do: {:ok, 2}
  defp ltf8_extra(byte) when byte < 0xF0, do: {:ok, 3}
  defp ltf8_extra(byte) when byte < 0xF8, do: {:ok, 4}
  defp ltf8_extra(byte) when byte < 0xFC, do: {:ok, 5}
  defp ltf8_extra(byte) when byte < 0xFE, do: {:ok, 6}
  defp ltf8_extra(0xFE), do: {:ok, 7}
  defp ltf8_extra(0xFF), do: {:ok, 8}

  defp limit_error(cursor, requested) do
    CRAM.Error.new(
      path: cursor.path,
      offset: offset(cursor),
      reason: :allocation_limit,
      detail: "read exceeds the configured maximum",
      data: %{requested: requested, max_bytes: cursor.max_read}
    )
  end

  defp truncated(cursor, offset) do
    CRAM.Error.new(
      path: cursor.path,
      offset: offset,
      reason: :truncated,
      detail: "CRAM structure ended early"
    )
  end
end
