defmodule CRAM.SourceTest do
  use ExUnit.Case, async: true

  test "binary source reads a slice and rejects a read past the end" do
    assert {:ok, source} = CRAM.Source.open({:binary, "CRAM"})
    assert 4 = CRAM.Source.size(source)
    assert {:ok, "CR"} = CRAM.Source.read(source, 0, 2)
    assert {:ok, <<>>} = CRAM.Source.read(source, 4, 0)

    assert {:error, %CRAM.Error{reason: :truncated, offset: 2}} =
             CRAM.Source.read(source, 2, 3)
  end

  test "allocation limit fails before copying the requested span" do
    assert {:ok, source} = CRAM.Source.open({:binary, "abcdef"})

    assert {:error, %CRAM.Error{reason: :allocation_limit, data: %{requested: 6, max_bytes: 2}}} =
             CRAM.Source.read(source, 0, 6, 2)
  end

  test "invalid ranges are rejected" do
    assert {:ok, source} = CRAM.Source.open({:binary, "ab"})
    assert {:error, %CRAM.Error{reason: :invalid_range}} = CRAM.Source.read(source, -1, 1)
    assert {:error, %CRAM.Error{reason: :invalid_range}} = CRAM.Source.read(source, 0, -1)
  end

  test "file source reads from disk and close makes later reads fail" do
    path = Path.join(System.tmp_dir!(), "cram-source-#{System.unique_integer([:positive])}.bin")
    File.write!(path, "hello cram")

    try do
      assert {:ok, source} = CRAM.Source.open(path)
      assert {:ok, "hello"} = CRAM.Source.read(source, 0, 5)
      assert {:ok, closed} = CRAM.Source.close(source)
      assert {:error, %CRAM.Error{reason: :closed}} = CRAM.Source.read(closed, 0, 1)
      assert {:ok, _again} = CRAM.Source.close(closed)
    after
      File.rm(path)
    end
  end

  test "missing files return an io error and do not create atoms from the path" do
    path = Path.join(System.tmp_dir!(), "cram-missing-#{System.unique_integer([:positive])}")
    assert {:error, %CRAM.Error{reason: :io, path: ^path}} = CRAM.Source.open(path)
  end

  test "inspect does not include payload bytes" do
    secret = "ACGT-SECRET-SEQUENCE"
    assert {:ok, source} = CRAM.Source.open({:binary, secret})
    refute inspect(source) =~ "ACGT"
    refute inspect(source) =~ "SECRET"
  end
end
