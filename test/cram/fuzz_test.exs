defmodule CRAM.FuzzTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias CRAM.Error
  alias CRAM.Reference.Local

  @tiny "test/fixtures/tiny.cram"
  @decode "test/fixtures/decode/no_ref.cram"
  @needs_ref "test/fixtures/decode/needs_ref.cram"
  @limits [
    max_container_bytes: 65_536,
    max_block_bytes: 65_536,
    max_header_bytes: 65_536,
    max_landmarks: 64,
    max_blocks: 64
  ]

  property "mutated length, checksum, block, and truncation bytes stay structured" do
    tiny = File.read!(@tiny)
    decode = File.read!(@decode)

    check all(bytes <- mutated([tiny, decode]), max_runs: 30) do
      assert :ok = accept(bytes)
    end
  end

  property "mutated ITF-8 prefixes decode or return an error tuple" do
    check all(bytes <- binary(max_length: 6), max_runs: 40) do
      assert match?({:ok, _value, _rest}, CRAM.Itf8.decode(bytes)) or
               match?({:error, _reason}, CRAM.Itf8.decode(bytes))
    end
  end

  test "CRAM 2.1 decode fails closed" do
    bytes = <<"CRAM", 2, 1>> <> :binary.copy("x", 20)
    {:ok, handle} = CRAM.open({:binary, bytes})
    assert {:ok, info} = CRAM.info(handle)
    assert info.version == {2, 1}
    refute info.supported
    assert {:error, %Error{reason: :unsupported_version}} = CRAM.read(handle)
    assert :ok = CRAM.close(handle)
  end

  test "a declared uncompressed size above the cap fails before allocation" do
    {:ok, handle} = CRAM.open({:binary, TinyCram.huge_raw_bytes()}, max_block_bytes: 1024)

    assert {:error, %Error{reason: :allocation_limit, data: %{raw_size: 2_000_000_000}}} =
             CRAM.info(handle)

    assert :ok = CRAM.close(handle)
  end

  test "an unknown reference name and a bad checksum use the stage 2 reasons" do
    fasta = Path.join(System.tmp_dir!(), "cram-fuzz-#{System.unique_integer([:positive])}.fa")
    File.write!(fasta, ">other\nAAAA\n")
    {:ok, local} = Local.new(fasta)

    {:ok, handle} = CRAM.open(@needs_ref, reference: local)
    assert {:error, missing} = CRAM.read(handle)
    assert missing.reason == :reference_missing
    refute String.contains?(inspect(missing), "TTCACCCA")
    assert :ok = CRAM.close(handle)

    {:ok, good} = Local.new("test/fixtures/decode/ref.fa")
    assert {:error, mismatch} = CRAM.Reference.fetch(good, "sq0", String.duplicate("0", 32))
    assert mismatch.reason == :reference_checksum_mismatch
    refute String.contains?(inspect(mismatch), "TTCACCCA")
    File.rm(fasta)
  end

  defp mutated(samples) do
    samples
    |> Enum.flat_map(fn bytes ->
      [
        truncated(bytes),
        flipped(bytes),
        length_field(bytes),
        checksum_field(bytes),
        stuffed(bytes)
      ]
    end)
    |> one_of()
  end

  defp truncated(bytes) do
    bind(integer(0..byte_size(bytes)), fn size ->
      constant(binary_part(bytes, 0, size))
    end)
  end

  defp flipped(bytes) do
    last = byte_size(bytes) - 1

    bind(integer(0..last), fn index ->
      bind(integer(0..255), fn value ->
        constant(replace_byte(bytes, index, value))
      end)
    end)
  end

  defp length_field(bytes) do
    bind(integer(0..0x00FF_FFFF), fn length ->
      constant(poke32(bytes, 26, length))
    end)
  end

  defp checksum_field(bytes) do
    bind(integer(0..0xFFFF_FFFF), fn crc ->
      constant(poke32(bytes, byte_size(bytes) - 4, crc))
    end)
  end

  defp stuffed(bytes) do
    last = byte_size(bytes) - 5

    bind(integer(26..last), fn offset ->
      constant(overwrite(bytes, offset, <<0xFF, 0xFF, 0xFF, 0x0F>>))
    end)
  end

  defp accept(bytes) do
    exercise(bytes)
  rescue
    _error in Error ->
      :ok

    error ->
      persist(bytes, error)
      reraise error, __STACKTRACE__
  catch
    kind, reason ->
      persist(bytes, {kind, reason})
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp exercise(bytes) do
    case CRAM.open({:binary, bytes}, @limits) do
      {:error, %Error{}} -> :ok
      {:ok, handle} -> walk(handle)
    end
  end

  defp walk(handle) do
    _ = CRAM.info(handle)
    _ = CRAM.header(handle)
    _ = take_containers(handle)
    _ = CRAM.read(handle, limit: 1)
    :ok
  after
    CRAM.close(handle)
  end

  defp take_containers(handle) do
    case CRAM.containers(handle) do
      {:ok, stream} -> Enum.take(stream, 2)
      {:error, %Error{}} -> :ok
    end
  end

  defp replace_byte(bytes, index, value) do
    <<head::binary-size(^index), _old, tail::binary>> = bytes
    <<head::binary, value, tail::binary>>
  end

  defp poke32(bytes, offset, value) do
    overwrite(bytes, offset, <<value::little-32>>)
  end

  defp overwrite(bytes, offset, chunk) do
    size = byte_size(chunk)
    <<head::binary-size(^offset), _old::binary-size(^size), tail::binary>> = bytes
    <<head::binary, chunk::binary, tail::binary>>
  end

  defp persist(bytes, reason) do
    File.mkdir_p!("test/fixtures/corpus")
    name = "crash-#{System.unique_integer([:positive])}"
    path = Path.join("test/fixtures/corpus", name <> ".bin")
    File.write!(path, bytes)
    note = inspect(reason, limit: 20, printable_limit: 200)
    File.write!(path <> ".txt", note)
  end
end
