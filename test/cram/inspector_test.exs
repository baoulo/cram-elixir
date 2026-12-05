defmodule CRAM.InspectorTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Cram.Info

  @fixture Path.expand("../fixtures/tiny.cram", __DIR__)

  test "spec EOF container bytes decode to the published fields" do
    binary = <<"CRAM", 3, 0, TinyCram.file_id()::binary>> <> TinyCram.eof()
    # The EOF container is not a SAM header. Parsing stops at that container
    # only after a real header, so this fixture is definition + header + EOF.
    _ = binary

    assert {:ok, handle} = CRAM.open({:binary, TinyCram.bytes()})
    assert {:ok, containers} = CRAM.containers(handle)
    list = Enum.to_list(containers)
    eof = List.last(list)

    assert eof.eof
    assert eof.reference_sequence_id == -1
    assert eof.alignment_start == 4_542_278
    assert eof.record_count == 0
    assert eof.crc32_ok
    assert eof.block_count == 1
    assert hd(eof.blocks).method_name == :raw
    assert hd(eof.blocks).content_type_name == :compression_header
    assert hd(eof.blocks).crc32_ok
    CRAM.close(handle)
  end

  test "golden fixture matches the builder and exposes the SAM header" do
    layout = TinyCram.layout()
    assert File.read!(@fixture) == layout.binary

    assert {:ok, handle} = CRAM.open(@fixture)
    assert {:ok, info} = CRAM.info(handle)
    assert info.version == {3, 0}
    assert info.supported
    assert info.file_id_text == TinyCram.file_id()
    assert info.container_count == 4
    assert info.eof
    assert info.block_methods == [:raw]
    assert [%{name: "sq0", length: 8, md5: md5}] = info.reference_sequences
    assert md5 == Base.encode16(:crypto.hash(:md5, "TTCACCCA"), case: :lower)

    assert {:ok, header} = CRAM.header(handle)
    assert header.raw == TinyCram.header_text()
    assert header.version == "1.6"
    assert header.sort_order == "unsorted"
    refute header.raw =~ "PATIENT"

    assert {:ok, context} = CRAM.export_context(handle)
    assert context.references == [%{name: "sq0", length: 8, md5: md5}]
    refute inspect(context) =~ "TTCACCCA"

    assert {:error, %CRAM.Error{reason: reason}} = CRAM.read(handle)
    assert reason in [:bad_slice, :io, :truncated]
    assert {:error, %CRAM.Error{reason: :unsupported}} = CRAM.write("out.cram", <<>>)
    assert :ok = CRAM.close(handle)
    assert {:error, %CRAM.Error{reason: :closed}} = CRAM.info(handle)
  end

  test "containers/1 does not read the second data container when halted early" do
    layout = TinyCram.layout()
    assert {:ok, handle} = CRAM.open({:binary, layout.binary})
    assert {:ok, stream} = CRAM.containers(handle)
    assert [first] = Enum.take(stream, 1)
    refute first.eof
    assert {:ok, max_offset} = CRAM.Handle.max_offset(handle)
    assert max_offset <= layout.header_end
    assert max_offset < layout.second_data_offset
    CRAM.close(handle)
  end

  test "gzip SAM header round-trips the text" do
    assert {:ok, handle} = CRAM.open({:binary, TinyCram.gzip_bytes()})
    assert {:ok, info} = CRAM.info(handle)
    assert info.version == {3, 1}
    assert :gzip in info.block_methods
    assert {:ok, header} = CRAM.header(handle)
    assert header.sequences |> hd() |> Map.get(:name) == "sq0"
    CRAM.close(handle)
  end

  test "truncated, bad magic, bad crc, oversized block, and oversized landmarks fail closed" do
    assert {:error, %CRAM.Error{reason: :truncated}} = CRAM.open({:binary, "CRAM"})

    assert {:error, %CRAM.Error{reason: :bad_magic}} =
             CRAM.open({:binary, String.duplicate("X", 26)})

    layout = TinyCram.layout()
    crc_offset = layout.crc_offset
    <<head::binary-size(^crc_offset), byte, tail::binary>> = layout.binary
    bad_crc = <<head::binary, Bitwise.bxor(byte, 0xFF), tail::binary>>
    assert {:ok, handle} = CRAM.open({:binary, bad_crc})
    assert {:error, %CRAM.Error{reason: :bad_crc}} = CRAM.info(handle)
    CRAM.close(handle)

    assert {:ok, huge} = CRAM.open({:binary, TinyCram.huge_raw_bytes()}, max_block_bytes: 1024)

    assert {:error, %CRAM.Error{reason: :allocation_limit, data: %{raw_size: 2_000_000_000}}} =
             CRAM.info(huge)

    CRAM.close(huge)

    assert {:ok, landmarks} =
             CRAM.open({:binary, TinyCram.huge_landmark_bytes()}, max_landmarks: 8)

    assert {:error, %CRAM.Error{reason: :allocation_limit, data: %{count: 1_000_000}}} =
             CRAM.info(landmarks)

    CRAM.close(landmarks)
  end

  test "a file without the EOF container is truncated in strict and permissive modes" do
    layout = TinyCram.layout()
    cut = binary_part(layout.binary, 0, layout.header_end)

    for mode <- [:strict, :permissive] do
      assert {:ok, handle} = CRAM.open({:binary, cut}, mode: mode)
      assert {:error, %CRAM.Error{reason: :truncated}} = CRAM.info(handle)
      CRAM.close(handle)
    end
  end

  test "CRAM 2.1 is reported and not walked" do
    assert {:ok, handle} = CRAM.open({:binary, TinyCram.version_bytes(2, 1)})
    assert {:ok, info} = CRAM.info(handle)
    assert info.version == {2, 1}
    refute info.supported
    assert info.container_count == nil
    assert {:error, %CRAM.Error{reason: :unsupported_version}} = CRAM.header(handle)
    assert {:error, %CRAM.Error{reason: :unsupported_version}} = CRAM.containers(handle)
    CRAM.close(handle)
  end

  test "permissive mode records an unknown block method and strict mode rejects it" do
    binary = unknown_method_file()
    assert {:ok, strict} = CRAM.open({:binary, binary}, mode: :strict)
    assert {:error, %CRAM.Error{reason: :unsupported_codec}} = CRAM.info(strict)
    CRAM.close(strict)

    assert {:ok, loose} = CRAM.open({:binary, binary}, mode: :permissive)
    assert {:ok, stream} = CRAM.containers(loose)
    containers = Enum.to_list(stream)
    header = hd(containers)
    assert Enum.any?(header.warnings, &(&1.reason == :unknown_method and &1.method == 99))
    CRAM.close(loose)
  end

  test "mix cram.info prints references without sequence bases" do
    import ExUnit.CaptureIO

    output =
      capture_io(fn ->
        assert :ok = Info.run([@fixture])
      end)

    assert output =~ "CRAM 3.0"
    assert output =~ "sq0"
    assert output =~ "LN:8"
    refute output =~ "TTCACCCA"
  end

  @tag :samtools
  test "header text matches samtools view -H" do
    samtools = System.find_executable("samtools")
    assert samtools

    dir = Path.join(System.tmp_dir!(), "cram-samtools-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    try do
      ref = Path.join(dir, "ref.fa")
      sam = Path.join(dir, "in.sam")
      cram = Path.join(dir, "out.cram")
      md5 = Base.encode16(:crypto.hash(:md5, TinyCram.reference()), case: :lower)
      File.write!(ref, ">sq0\n#{TinyCram.reference()}\n")

      File.write!(sam, """
      @HD\tVN:1.6\tSO:unsorted
      @SQ\tSN:sq0\tLN:8\tM5:#{md5}
      read1\t0\tsq0\t1\t60\t4M\t*\t0\t0\tTTCA\t????
      """)

      {write_out, write_status} =
        System.cmd(samtools, ["view", "-C", "-T", ref, "-o", cram, sam], stderr_to_stdout: true)

      assert write_status == 0, write_out

      {header_out, header_status} =
        System.cmd(samtools, ["view", "-H", cram], stderr_to_stdout: true)

      assert header_status == 0, header_out

      # `samtools view -H` appends a @PG line for itself. Drop that line and compare the stored header.
      shown =
        header_out
        |> String.split("\n", trim: true)
        |> Enum.reject(&String.contains?(&1, "view -H"))

      assert {:ok, handle} = CRAM.open(cram)
      assert {:ok, header} = CRAM.header(handle)
      assert String.split(String.trim(header.raw), "\n") == shown
      assert header.raw =~ "SN:sq0"
      assert header.raw =~ "M5:#{md5}"
      CRAM.close(handle)
    after
      File.rm_rf!(dir)
    end
  end

  defp unknown_method_file do
    payload = <<0>>

    covered =
      <<99, 4, CRAM.Itf8.encode!(1)::binary, CRAM.Itf8.encode!(1)::binary,
        CRAM.Itf8.encode!(1)::binary, payload::binary>>

    block = covered <> <<:erlang.crc32(covered)::little-unsigned-32>>
    body = block

    prefix =
      IO.iodata_to_binary([
        <<byte_size(body)::little-signed-32>>,
        CRAM.Itf8.encode!(-1),
        CRAM.Itf8.encode!(0),
        CRAM.Itf8.encode!(0),
        CRAM.Itf8.encode!(0),
        CRAM.Ltf8.encode!(0),
        CRAM.Ltf8.encode!(0),
        CRAM.Itf8.encode!(1),
        CRAM.Itf8.encode!(0)
      ])

    container = prefix <> <<:erlang.crc32(prefix)::little-unsigned-32>> <> body
    <<"CRAM", 3, 0, TinyCram.file_id()::binary, container::binary, TinyCram.eof()::binary>>
  end
end
