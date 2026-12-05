defmodule CRAM.CraiTest do
  use ExUnit.Case, async: true

  @crai "test/fixtures/regions/sample.cram.crai"
  @cram "test/fixtures/regions/sample.cram"

  test "the committed index has a 1-based slice start and an unmapped bin" do
    assert {:ok, [mapped, unmapped]} = CRAM.Crai.read(@crai)
    assert mapped.reference_sequence_id == 0
    assert mapped.alignment_start == 1
    assert mapped.alignment_span == 8
    assert unmapped.reference_sequence_id == nil
    assert unmapped.alignment_start == 0
  end

  test "a non-integer and an oversized line are rejected" do
    assert {:error, bad} = CRAM.Crai.parse("0\t1\tnope\t0\t0\t0\n")
    assert bad.reason == :bad_header

    huge = String.duplicate("1", 5_000)
    assert {:error, oversize} = CRAM.Crai.parse(huge <> "\n")
    assert oversize.reason == :allocation_limit
  end

  @tag :samtools
  test "region membership matches samtools view, including an empty region and unmapped reads" do
    samtools = System.find_executable("samtools")
    {:ok, handle} = CRAM.open(@cram)

    for region <- ["sq0:1-4", "sq0:5-8", "sq0:2-3", "sq0:9-9"] do
      assert names(handle, region: region) == samtools_names(samtools, [@cram, region])
    end

    assert names(handle, region: :unmapped) == samtools_names(samtools, [@cram, "*"])
    assert {:error, %CRAM.Error{reason: :unsupported}} = CRAM.write("out.cram", <<>>)
    assert :ok = CRAM.close(handle)
  end

  defp names(handle, opts) do
    assert {:ok, records} = CRAM.read(handle, opts)
    Enum.map(records, & &1.qname)
  end

  defp samtools_names(samtools, args) do
    {output, 0} = System.cmd(samtools, ["view" | args])

    output
    |> String.split("\n", trim: true)
    |> Enum.map(fn line -> line |> String.split("\t") |> hd() end)
  end
end
