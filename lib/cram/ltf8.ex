defmodule CRAM.Ltf8 do
  @moduledoc """
  LTF-8 integer codec from CRAM v3 section 2.3.

  An LTF-8 value is a signed 64-bit integer. The prefix works like ITF-8 but
  extends to nine bytes so a full 64-bit pattern fits. A first byte of `0xFF`
  means the next eight bytes are the value. Encoding uses the shortest prefix
  that can hold the two's-complement bit pattern.
  """

  import Bitwise

  @min -9_223_372_036_854_775_808
  @max 9_223_372_036_854_775_807

  @typedoc """
  Why `decode/1` rejected the bytes. `:truncated` means the prefix promised
  more bytes than `binary` contains.
  """
  @type decode_error :: :truncated

  @doc """
  Encode a signed 64-bit integer.

      iex> CRAM.Ltf8.encode(0)
      {:ok, <<0>>}

      iex> CRAM.Ltf8.encode(128)
      {:ok, <<0x80, 128>>}

      iex> CRAM.Ltf8.encode(9_223_372_036_854_775_808)
      {:error, :overflow}
  """
  @spec encode(integer()) :: {:ok, binary()} | {:error, :overflow}
  def encode(value) when is_integer(value) and value >= @min and value <= @max do
    {:ok, encode_bits(unsigned64(value))}
  end

  def encode(value) when is_integer(value), do: {:error, :overflow}

  @doc """
  Encode a signed 64-bit integer or raise `CRAM.Error`.

  `value` must fit in a signed 64-bit integer. A value outside that range
  raises `CRAM.Error` with `reason: :overflow`.

      iex> CRAM.Ltf8.encode!(128)
      <<0x80, 128>>

      iex> CRAM.Ltf8.encode!(9_223_372_036_854_775_808)
      ** (CRAM.Error) cram: overflow: LTF-8 value is outside int64
  """
  @spec encode!(integer()) :: binary()
  def encode!(value) do
    case encode(value) do
      {:ok, encoded} ->
        encoded

      {:error, reason} ->
        raise CRAM.Error, reason: reason, detail: "LTF-8 value is outside int64"
    end
  end

  @doc """
  Decode one LTF-8 integer from the front of `binary`.

      iex> {:ok, 128, <<9>>} = CRAM.Ltf8.decode(<<0x80, 128, 9>>)
      {:ok, 128, <<9>>}

      iex> CRAM.Ltf8.decode(<<0x80>>)
      {:error, :truncated}
  """
  @spec decode(binary()) :: {:ok, integer(), binary()} | {:error, decode_error()}
  def decode(binary) when is_binary(binary) do
    case decode_bits(binary) do
      {:ok, bits, rest} -> {:ok, signed64(bits), rest}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Decode one LTF-8 integer or raise `CRAM.Error`.

  Returns `{value, rest}`. A short prefix raises `CRAM.Error` with
  `reason: :truncated`.

      iex> CRAM.Ltf8.decode!(<<0>>)
      {0, <<>>}

      iex> CRAM.Ltf8.decode!(<<0x80>>)
      ** (CRAM.Error) cram: truncated: LTF-8 input ended early
  """
  @spec decode!(binary()) :: {integer(), binary()}
  def decode!(binary) do
    case decode(binary) do
      {:ok, value, rest} ->
        {value, rest}

      {:error, reason} ->
        raise CRAM.Error, reason: reason, detail: "LTF-8 input ended early"
    end
  end

  defp unsigned64(value) when value < 0, do: value + 0x1_0000_0000_0000_0000
  defp unsigned64(value), do: value

  defp signed64(bits) when bits >= 0x8000_0000_0000_0000, do: bits - 0x1_0000_0000_0000_0000
  defp signed64(bits), do: bits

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

  defp encode_bits(value) when value < 0x8_0000_0000 do
    <<bor(0xF0, band(bsr(value, 32), 0x07)), band(value, 0xFFFF_FFFF)::unsigned-integer-size(32)>>
  end

  defp encode_bits(value) when value < 0x400_0000_0000 do
    <<bor(0xF8, band(bsr(value, 40), 0x03)),
      band(value, 0xFF_FFFF_FFFF)::unsigned-integer-size(40)>>
  end

  defp encode_bits(value) when value < 0x2_0000_0000_0000 do
    <<bor(0xFC, band(bsr(value, 48), 0x01)),
      band(value, 0xFFFF_FFFF_FFFF)::unsigned-integer-size(48)>>
  end

  defp encode_bits(value) when value < 0x100_0000_0000_0000 do
    <<0xFE, value::unsigned-integer-size(56)>>
  end

  defp encode_bits(value) do
    <<0xFF, value::unsigned-integer-size(64)>>
  end

  defp decode_bits(<<byte, rest::binary>>) when byte < 0x80, do: {:ok, byte, rest}

  defp decode_bits(<<byte, b1, rest::binary>>) when byte < 0xC0 do
    {:ok, bor(bsl(band(byte, 0x3F), 8), b1), rest}
  end

  defp decode_bits(<<byte, b1, b2, rest::binary>>) when byte < 0xE0 do
    {:ok, bor(bor(bsl(band(byte, 0x1F), 16), bsl(b1, 8)), b2), rest}
  end

  defp decode_bits(<<byte, b1, b2, b3, rest::binary>>) when byte < 0xF0 do
    {:ok, bor(bor(bsl(band(byte, 0x0F), 24), bsl(b1, 16)), bor(bsl(b2, 8), b3)), rest}
  end

  defp decode_bits(<<byte, low::unsigned-integer-size(32), rest::binary>>) when byte < 0xF8 do
    {:ok, bor(bsl(band(byte, 0x07), 32), low), rest}
  end

  defp decode_bits(<<byte, low::unsigned-integer-size(40), rest::binary>>) when byte < 0xFC do
    {:ok, bor(bsl(band(byte, 0x03), 40), low), rest}
  end

  defp decode_bits(<<byte, low::unsigned-integer-size(48), rest::binary>>) when byte < 0xFE do
    {:ok, bor(bsl(band(byte, 0x01), 48), low), rest}
  end

  defp decode_bits(<<0xFE, low::unsigned-integer-size(56), rest::binary>>) do
    {:ok, low, rest}
  end

  defp decode_bits(<<0xFF, low::unsigned-integer-size(64), rest::binary>>) do
    {:ok, low, rest}
  end

  defp decode_bits(_binary), do: {:error, :truncated}
end
