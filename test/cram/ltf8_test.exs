defmodule CRAM.Ltf8Test do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest CRAM.Ltf8

  @min -9_223_372_036_854_775_808
  @max 9_223_372_036_854_775_807

  test "boundary widths use the expected prefix" do
    assert {:ok, <<0>>} = CRAM.Ltf8.encode(0)
    assert {:ok, <<0x7F>>} = CRAM.Ltf8.encode(127)
    assert {:ok, <<0x80, 128>>} = CRAM.Ltf8.encode(128)
    assert {:ok, <<0xFF, _::binary>>} = CRAM.Ltf8.encode(-1)
    assert {:ok, <<0xFF, _::binary>>} = CRAM.Ltf8.encode(@min)
  end

  test "bang variants encode and raise" do
    assert <<0>> = CRAM.Ltf8.encode!(0)
    assert {0, <<>>} = CRAM.Ltf8.decode!(<<0>>)
    assert_raise CRAM.Error, ~r/overflow/, fn -> CRAM.Ltf8.encode!(@max + 1) end
    assert_raise CRAM.Error, ~r/truncated/, fn -> CRAM.Ltf8.decode!(<<0x80>>) end
  end

  test "rejects integers outside int64" do
    assert {:error, :overflow} = CRAM.Ltf8.encode(@min - 1)
    assert {:error, :overflow} = CRAM.Ltf8.encode(@max + 1)
  end

  test "truncated prefixes fail" do
    assert {:error, :truncated} = CRAM.Ltf8.decode(<<>>)
    assert {:error, :truncated} = CRAM.Ltf8.decode(<<0xFE, 1, 2, 3>>)
    assert {:error, :truncated} = CRAM.Ltf8.decode(<<0xFF, 0, 0, 0, 0, 0, 0, 0>>)
  end

  property "encode/decode round trip preserves int64 samples" do
    check all(value <- integer(@min..@max)) do
      {:ok, encoded} = CRAM.Ltf8.encode(value)
      assert {:ok, ^value, <<>>} = CRAM.Ltf8.decode(encoded)
    end
  end

  test "each prefix class round-trips a value in that class" do
    classes = [
      0,
      127,
      128,
      0x3FFF,
      0x4000,
      0x1F_FFFF,
      0x20_0000,
      0xFFF_FFFF,
      0x1000_0000,
      0x7_FFFF_FFFF,
      0x8_0000_0000,
      0x3FF_FFFF_FFFF,
      0x400_0000_0000,
      0x1_FFFF_FFFF_FFFF,
      0x2_0000_0000_0000,
      0xFF_FFFF_FFFF_FFFF,
      0x100_0000_0000_0000,
      @max,
      -1,
      @min
    ]

    for value <- classes do
      {:ok, encoded} = CRAM.Ltf8.encode(value)
      assert {:ok, ^value, <<>>} = CRAM.Ltf8.decode(encoded)
    end
  end
end
