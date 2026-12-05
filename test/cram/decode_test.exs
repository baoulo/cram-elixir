defmodule CRAM.DecodeTest do
  use ExUnit.Case, async: false

  alias CRAM.Reference.Local

  @needs "test/fixtures/decode/needs_ref.cram"
  @free "test/fixtures/decode/no_ref.cram"
  @fasta "test/fixtures/decode/ref.fa"

  test "a file that stores its own bases decodes without a reference provider" do
    {:ok, handle} = CRAM.open(@free)
    assert {:ok, records} = CRAM.read(handle)
    assert_core(records)
    assert :ok = CRAM.close(handle)
  end

  test "a reference-backed file uses the provider and does not require a network" do
    {:ok, local} = Local.new(@fasta)
    {:ok, handle} = CRAM.open(@needs, reference: local)
    assert {:ok, records} = CRAM.read(handle, limit: 1)
    assert length(records) == 1
    assert hd(records).seq == "TTCACCCA"
    assert :ok = CRAM.close(handle)

    {:ok, handle} = CRAM.open({:binary, File.read!(@needs)}, reference: local)
    assert {:ok, records} = CRAM.read(handle)
    assert_core(records)
    assert :ok = CRAM.close(handle)
  end

  test "halting a stream does not decode the rest of the file into that stream" do
    {:ok, handle} = CRAM.open(@free)
    assert {:ok, stream} = CRAM.stream(handle, batch_size: 1)
    assert [first] = Enum.take(stream, 1)
    assert first.qname == "read1"
    assert {:ok, info} = CRAM.info(handle)
    assert info.eof
    assert :ok = CRAM.close(handle)
  end

  test "a missing reference is a structured error and does not abort later inspection" do
    {:ok, handle} = CRAM.open(@needs)
    assert {:error, error} = CRAM.read(handle)
    assert error.reason == :reference_missing
    refute inspect(error) =~ "TTCACCCA"
    refute Map.has_key?(error.data, :sequence)
    assert {:ok, _info} = CRAM.info(handle)
    assert :ok = CRAM.close(handle)
  end

  test "a corrupted container returns a structured error" do
    bytes = File.read!(@free)

    flipped =
      binary_part(bytes, 0, 400) <>
        <<Bitwise.bxor(:binary.at(bytes, 400), 0xFF)>> <>
        binary_part(bytes, 401, byte_size(bytes) - 401)

    path = Path.join(System.tmp_dir!(), "cram-corrupt-#{System.unique_integer([:positive])}.cram")
    File.write!(path, flipped)

    {:ok, handle} = CRAM.open(path)
    assert {:error, %CRAM.Error{}} = CRAM.read(handle)
    assert :ok = CRAM.close(handle)
    assert {:ok, healthy} = CRAM.open(@free)
    assert {:ok, info} = CRAM.info(healthy)
    assert info.eof
    assert :ok = CRAM.close(healthy)
  end

  @tag :samtools
  test "records match samtools view for a reference-backed file and a reference-free file" do
    samtools = System.find_executable("samtools")
    {:ok, local} = Local.new(@fasta)

    assert_samtools(samtools, ["-T", @fasta, @needs], @needs, local)
    assert_samtools(samtools, [@free], @free, nil)
  end

  defp assert_samtools(samtools, args, path, reference) do
    {output, 0} = System.cmd(samtools, ["view" | args])
    opts = if reference, do: [reference: reference], else: []
    {:ok, handle} = CRAM.open(path, opts)
    assert {:ok, records} = CRAM.read(handle)
    assert :ok = CRAM.close(handle)

    expected =
      output
      |> String.split("\n", trim: true)
      |> Enum.map(&parse_sam/1)

    assert length(records) == length(expected)

    Enum.zip(records, expected)
    |> Enum.each(fn {record, line} ->
      assert record.qname == line.qname
      assert record.flag == line.flag
      assert record.rname == line.rname
      assert (record.pos || 0) == line.pos
      assert (record.mapq || 255) == line.mapq
      assert record.cigar == line.cigar
      assert record.rnext == line.rnext
      assert (record.pnext || 0) == line.pnext
      assert record.tlen == line.tlen
      assert (record.seq || "*") == line.seq
      assert (record.qual || "*") == line.qual
      assert tags_match?(record.tags, line.tags)
    end)
  end

  defp parse_sam(line) do
    [qname, flag, rname, pos, mapq, cigar, rnext, pnext, tlen, seq, qual | tags] =
      String.split(line, "\t")

    %{
      qname: qname,
      flag: String.to_integer(flag),
      rname: rname,
      pos: String.to_integer(pos),
      mapq: String.to_integer(mapq),
      cigar: cigar,
      rnext: rnext,
      pnext: String.to_integer(pnext),
      tlen: String.to_integer(tlen),
      seq: seq,
      qual: qual,
      tags: tags
    }
  end

  defp tags_match?(actual, sam_tags) do
    Enum.reject(sam_tags, fn tag ->
      String.starts_with?(tag, "MD:") or String.starts_with?(tag, "NM:")
    end)
    |> Enum.all?(fn tag ->
      [name, type, value] = String.split(tag, ":", parts: 3)

      Enum.any?(actual, fn
        {^name, decoded} -> tag_value?(type, value, decoded)
        _other -> false
      end)
    end)
  end

  defp tag_value?("Z", value, decoded), do: decoded == value
  defp tag_value?("A", <<byte>>, {:char, <<byte>>}), do: true

  defp tag_value?("i", value, decoded) when is_integer(decoded),
    do: decoded == String.to_integer(value)

  defp tag_value?("f", value, decoded) when is_float(decoded),
    do: decoded == String.to_float(value)

  defp tag_value?("H", value, {:hex, bytes}) do
    expected = Base.decode16!(value, case: :mixed)
    bytes == expected
  end

  defp tag_value?(_type, _value, _decoded), do: false

  defp assert_core(records) do
    assert [
             %{
               qname: "read1",
               flag: 0,
               rname: "sq0",
               pos: 1,
               mapq: 60,
               cigar: "8M",
               seq: "TTCACCCA",
               qual: "IIIIIIII"
             },
             %{
               qname: "read2",
               flag: 4,
               rname: "*",
               pos: nil,
               mapq: 0,
               cigar: "*",
               seq: "AAAA",
               qual: nil
             }
           ] = records

    assert {"xx", 3} in Enum.at(records, 1).tags
    assert {"XH", {:hex, "A"}} in Enum.at(records, 1).tags
  end
end
