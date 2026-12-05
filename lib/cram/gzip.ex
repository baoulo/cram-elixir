defmodule CRAM.Gzip do
  @moduledoc """
  Internal. Inflates gzip with a byte cap. Not part of the supported API.
  """

  # Gzip inflate with a hard cap on the inflated byte count.
  # Uses `:zlib.safeInflate/2` so a declared-small block cannot grow without a check.

  @doc false
  @spec gunzip(binary(), pos_integer()) ::
          {:ok, binary()} | {:error, :bad_gzip | :allocation_limit}
  def gunzip(data, max) when is_binary(data) and is_integer(max) and max >= 0 do
    z = :zlib.open()

    try do
      :ok = :zlib.inflateInit(z, 16 + 15)
      inflate(z, data, max, 0, [])
    after
      :zlib.close(z)
    end
  catch
    :error, {:badarg, _} -> {:error, :bad_gzip}
    :error, :data_error -> {:error, :bad_gzip}
    :error, :einval -> {:error, :bad_gzip}
  end

  defp inflate(z, data, max, size, acc) do
    case :zlib.safeInflate(z, data) do
      {:continue, output} ->
        account(z, <<>>, max, size, output, acc)

      {:finished, output} ->
        finish(max, size, output, acc)

      {:need_dictionary, _output} ->
        {:error, :bad_gzip}
    end
  end

  defp account(z, next_input, max, size, output, acc) do
    produced = IO.iodata_length(output)

    if size + produced > max do
      {:error, :allocation_limit}
    else
      inflate(z, next_input, max, size + produced, [output | acc])
    end
  end

  defp finish(max, size, output, acc) do
    produced = IO.iodata_length(output)

    if size + produced > max do
      {:error, :allocation_limit}
    else
      {:ok, IO.iodata_to_binary(Enum.reverse([output | acc]))}
    end
  end
end
