defmodule CRAM.Itf8Test do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest CRAM.Itf8

  @min -2_147_483_648
  @max 2_147_483_647

  describe "encode/1" do
    test "uses the EOF container's encoding of -1 and 4542278" do
      assert {:ok, <<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>} = CRAM.Itf8.encode(-1)
      assert {:ok, <<0xE0, 0x45, 0x4F, 0x46>>} = CRAM.Itf8.encode(4_542_278)
    end

    test "round-trips one value in each prefix width" do
      values = [
        0,
        127,
        128,
        0x3FFF,
        0x4000,
        0x1F_FFFF,
        0x20_0000,
        0xFFF_FFFF,
        0x1000_0000,
        @min,
        @max
      ]

      for value <- values do
        assert {:ok, encoded} = CRAM.Itf8.encode(value)
        assert {:ok, ^value, <<>>} = CRAM.Itf8.decode(encoded)
      end

      assert <<0>> = CRAM.Itf8.encode!(0)
      assert {0, <<>>} = CRAM.Itf8.decode!(<<0>>)
    end

    test "rejects integers outside int32" do
      assert {:error, :overflow} = CRAM.Itf8.encode(@min - 1)
      assert {:error, :overflow} = CRAM.Itf8.encode(@max + 1)
    end

    test "encode!/1 raises CRAM.Error" do
      assert_raise CRAM.Error, ~r/overflow/, fn -> CRAM.Itf8.encode!(@max + 1) end
    end
  end

  describe "decode/1" do
    test "accepts a non-canonical two-byte zero" do
      assert {:ok, 0, <<>>} = CRAM.Itf8.decode(<<0x80, 0x00>>)
    end

    test "ignores unused high bits in the five-byte tail" do
      canonical = <<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>
      with_high_bits = <<0xFF, 0xFF, 0xFF, 0xFF, 0xFF>>
      assert {:ok, -1, <<>>} = CRAM.Itf8.decode(canonical)
      assert {:ok, -1, <<>>} = CRAM.Itf8.decode(with_high_bits)
    end

    test "returns truncated when the prefix promises more bytes" do
      assert {:error, :truncated} = CRAM.Itf8.decode(<<>>)
      assert {:error, :truncated} = CRAM.Itf8.decode(<<0x80>>)
      assert {:error, :truncated} = CRAM.Itf8.decode(<<0xF0, 1, 2, 3>>)
    end

    test "decode!/1 raises CRAM.Error" do
      assert_raise CRAM.Error, ~r/truncated/, fn -> CRAM.Itf8.decode!(<<0x80>>) end
    end
  end

  property "encode/decode round trip preserves every int32" do
    check all(value <- integer(@min..@max)) do
      {:ok, encoded} = CRAM.Itf8.encode(value)
      assert {:ok, ^value, <<>>} = CRAM.Itf8.decode(encoded)
      assert {:ok, ^value, "tail"} = CRAM.Itf8.decode(encoded <> "tail")
    end
  end

  property "dropping the last encoded byte is truncated" do
    check all(value <- integer(@min..@max), value not in 0..127) do
      {:ok, encoded} = CRAM.Itf8.encode(value)
      assert byte_size(encoded) > 1
      chopped = binary_part(encoded, 0, byte_size(encoded) - 1)
      assert {:error, :truncated} = CRAM.Itf8.decode(chopped)
    end
  end
end
