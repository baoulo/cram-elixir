defmodule CRAM.Itf8 do
  @moduledoc """
  ITF-8 integer codec from CRAM v3 section 2.3.

  An ITF-8 value is a signed 32-bit integer. The on-disk form stores the
  two's-complement bit pattern, so `-1` is the unsigned value `0xFFFFFFFF`
  and occupies five bytes. Encoding uses the shortest prefix that can hold
  that bit pattern, matching HTSlib.

  Unused high bits in the five-byte tail are ignored on decode, which is what
  the specification describes ("only 4 lower bits used in the last byte").
  """

  import Bitwise

  @min -2_147_483_648
  @max 2_147_483_647

  @typedoc """
  Why `decode/1` rejected the bytes. `:truncated` means the prefix promised
  more bytes than `binary` contains.
  """
  @type decode_error :: :truncated

  @doc """
  Encode a signed 32-bit integer.

      iex> CRAM.Itf8.encode(0)
      {:ok, <<0>>}

      iex> CRAM.Itf8.encode(-1)
      {:ok, <<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>}

      iex> CRAM.Itf8.encode(4_542_278)
      {:ok, <<0xE0, 0x45, 0x4F, 0x46>>}

      iex> CRAM.Itf8.encode(2_147_483_648)
      {:error, :overflow}
  """
  @spec encode(integer()) :: {:ok, binary()} | {:error, :overflow}
  def encode(value) when is_integer(value) and value >= @min and value <= @max do
    {:ok, encode_bits(unsigned32(value))}
  end

  def encode(value) when is_integer(value), do: {:error, :overflow}

  @doc """
  Encode a signed 32-bit integer or raise `CRAM.Error`.

  `value` must fit in a signed 32-bit integer. Success returns the binary.
  A value outside that range raises `CRAM.Error` with `reason: :overflow`.

      iex> CRAM.Itf8.encode!(0)
      <<0>>

      iex> CRAM.Itf8.encode!(2_147_483_648)
      ** (CRAM.Error) cram: overflow: ITF-8 value is outside int32
  """
  @spec encode!(integer()) :: binary()
  def encode!(value) do
    case encode(value) do
      {:ok, encoded} ->
        encoded

      {:error, reason} ->
        raise CRAM.Error, reason: reason, detail: "ITF-8 value is outside int32"
    end
  end

  @doc """
  Decode one ITF-8 integer from the front of `binary`.

  Returns `{:ok, value, rest}`. `value` is a signed integer.

      iex> CRAM.Itf8.decode(<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F, 1>>)
      {:ok, -1, <<1>>}

      iex> CRAM.Itf8.decode(<<>>)
      {:error, :truncated}
  """
  @spec decode(binary()) :: {:ok, integer(), binary()} | {:error, decode_error()}
  def decode(binary) when is_binary(binary) do
    case decode_bits(binary) do
      {:ok, bits, rest} -> {:ok, signed32(bits), rest}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Decode one ITF-8 integer or raise `CRAM.Error`.

  Returns `{value, rest}`. A short prefix raises `CRAM.Error` with
  `reason: :truncated`.

      iex> CRAM.Itf8.decode!(<<0>>)
      {0, <<>>}

      iex> CRAM.Itf8.decode!(<<0x80>>)
      ** (CRAM.Error) cram: truncated: ITF-8 input ended early
  """
  @spec decode!(binary()) :: {integer(), binary()}
  def decode!(binary) do
    case decode(binary) do
      {:ok, value, rest} ->
        {value, rest}

      {:error, reason} ->
        raise CRAM.Error, reason: reason, detail: "ITF-8 input ended early"
    end
  end

  defp unsigned32(value) when value < 0, do: value + 0x1_0000_0000
  defp unsigned32(value), do: value

  defp signed32(bits) when bits >= 0x8000_0000, do: bits - 0x1_0000_0000
  defp signed32(bits), do: bits

  defp encode_bits(value) when value < 0x80, do: <<value>>

  defp encode_bits(value) when value < 0x4000 do
    <<bor(bsr(value, 8), 0x80), band(value, 0xFF)>>
  end

  defp encode_bits(value) when value < 0x20_0000 do
    <<bor(bsr(value, 16), 0xC0), band(bsr(value, 8), 0xFF), band(value, 0xFF)>>
  end

  defp encode_bits(value) when value < 0x1000_0000 do
    <<
      bor(bsr(value, 24), 0xE0),
      band(bsr(value, 16), 0xFF),
      band(bsr(value, 8), 0xFF),
      band(value, 0xFF)
    >>
  end

  defp encode_bits(value) do
    <<
      bor(0xF0, band(bsr(value, 28), 0x0F)),
      band(bsr(value, 20), 0xFF),
      band(bsr(value, 12), 0xFF),
      band(bsr(value, 4), 0xFF),
      band(value, 0x0F)
    >>
  end

  defp decode_bits(<<byte, rest::binary>>) when byte < 0x80, do: {:ok, byte, rest}

  defp decode_bits(<<byte, b1, rest::binary>>) when byte < 0xC0 do
    {:ok, bor(bsl(band(byte, 0x3F), 8), b1), rest}
  end

  defp decode_bits(<<byte, b1, b2, rest::binary>>) when byte < 0xE0 do
    {:ok, bor(bor(bsl(band(byte, 0x1F), 16), bsl(b1, 8)), b2), rest}
  end

  defp decode_bits(<<byte, b1, b2, b3, rest::binary>>) when byte < 0xF0 do
    value =
      bor(
        bor(bsl(band(byte, 0x0F), 24), bsl(b1, 16)),
        bor(bsl(b2, 8), b3)
      )

    {:ok, value, rest}
  end

  defp decode_bits(<<byte, b1, b2, b3, b4, rest::binary>>) when byte >= 0xF0 do
    value =
      bor(
        bor(bsl(band(byte, 0x0F), 28), bsl(b1, 20)),
        bor(bor(bsl(b2, 12), bsl(b3, 4)), band(b4, 0x0F))
      )

    {:ok, value, rest}
  end

  defp decode_bits(_binary), do: {:error, :truncated}
end
