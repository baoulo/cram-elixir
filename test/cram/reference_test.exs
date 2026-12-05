defmodule CRAM.ReferenceTest do
  use ExUnit.Case, async: true

  alias CRAM.Error
  alias CRAM.Reference
  alias CRAM.Reference.Cache
  alias CRAM.Reference.Local
  alias CRAM.Reference.Refget

  @sequence "TTCACCCA"
  @md5 "be19336b7e15968f7ac7dc82493d9cd8"

  defmodule Counting do
    @moduledoc false
    defstruct [:pid, :sequence, :md5]

    def fetch(%__MODULE__{pid: pid, sequence: sequence, md5: md5}, name, expected) do
      Agent.update(pid, &(&1 + 1))

      if expected == md5 do
        {:ok, sequence}
      else
        {:error,
         Error.new(
           reason: :reference_checksum_mismatch,
           data: %{name: name, expected_md5: expected}
         )}
      end
    end
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "cram-ref-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    {:ok, dir: dir}
  end

  test "local FASTA matches the SAM MD5 after whitespace and case folding", %{dir: dir} do
    path = Path.join(dir, "sq0.fa")
    File.write!(path, ">sq0 synthetic\ntt ca\nccca\n")

    {:ok, provider} = Local.new(path)
    assert {:ok, @sequence} = Reference.fetch(provider, "sq0", @md5)
  end

  test "a sibling fai selects the named record", %{dir: dir} do
    path = Path.join(dir, "refs.fa")
    fasta = ">other\nAAAA\n>sq0\n#{@sequence}\n"
    File.write!(path, fasta)
    offset = byte_size(">other\nAAAA\n>sq0\n")
    File.write!(path <> ".fai", "sq0\t8\t#{offset}\t8\t9\n")

    {:ok, provider} = Local.new(path)
    assert {:ok, @sequence} = Reference.fetch(provider, "sq0", @md5)
  end

  test "missing, empty, and mismatched references omit bases", %{dir: dir} do
    path = Path.join(dir, "sq0.fa")
    File.write!(path, ">sq0\n#{@sequence}\n>empty\n\n")
    {:ok, provider} = Local.new(path)

    assert {:error, missing} = Reference.fetch(provider, "absent", @md5)
    assert missing.reason == :reference_missing
    assert missing.data.name == "absent"
    refute bases?(missing)

    assert {:error, empty} = Reference.fetch(provider, "empty", @md5)
    assert empty.reason == :reference_missing
    refute bases?(empty)

    assert {:error, mismatch} = Reference.fetch(provider, "sq0", String.duplicate("ab", 16))
    assert mismatch.reason == :reference_checksum_mismatch
    assert mismatch.data.expected_md5 == String.duplicate("ab", 16)
    assert mismatch.data.actual_md5 == @md5
    refute bases?(mismatch)
    refute Map.has_key?(mismatch.data, :sequence)
  end

  test "a checksum that is not 32 hex digits is not used as a path", %{dir: dir} do
    path = Path.join(dir, "sq0.fa")
    File.write!(path, ">sq0\n#{@sequence}\n")
    {:ok, local} = Local.new(path)
    cache_dir = Path.join(dir, "cache")
    File.mkdir!(cache_dir)
    {:ok, cache} = Cache.new(cache_dir, local)

    assert {:error, error} = Reference.fetch(cache, "sq0", "../etc/passwd")
    assert error.reason == :reference_checksum_mismatch
    assert File.ls!(cache_dir) == []
    refute bases?(error)
  end

  test "the cache stores one accepted sequence and rechecks it", %{dir: dir} do
    {:ok, pid} = Agent.start_link(fn -> 0 end)
    upstream = %Counting{pid: pid, sequence: @sequence, md5: @md5}
    cache_dir = Path.join(dir, "cache")
    File.mkdir!(cache_dir)
    {:ok, cache} = Cache.new(cache_dir, upstream)

    assert {:ok, @sequence} = Reference.fetch(cache, "sq0", @md5)
    assert {:ok, @sequence} = Reference.fetch(cache, "sq0", @md5)
    assert Agent.get(pid, & &1) == 1
    assert File.read!(Path.join(cache_dir, @md5)) == @sequence
  end

  test "a tampered cache entry is rejected", %{dir: dir} do
    cache_dir = Path.join(dir, "cache")
    File.mkdir!(cache_dir)
    File.write!(Path.join(cache_dir, @md5), "AAAAAAAA")
    {:ok, pid} = Agent.start_link(fn -> 0 end)
    upstream = %Counting{pid: pid, sequence: @sequence, md5: @md5}
    {:ok, cache} = Cache.new(cache_dir, upstream)

    assert {:error, error} = Reference.fetch(cache, "sq0", @md5)
    assert error.reason == :reference_checksum_mismatch
    refute bases?(error)
    assert Agent.get(pid, & &1) == 0
  end

  test "refget stays offline unless allow_network is true" do
    {:ok, closed} = Refget.new("http://127.0.0.1:9")
    assert {:error, error} = Reference.fetch(closed, "sq0", @md5)
    assert error.reason == :network_disabled
    refute bases?(error)

    stub = RefgetStub.start(200, @sequence)

    on_exit(fn -> RefgetStub.stop(stub) end)

    {:ok, open} = Refget.new("http://127.0.0.1:#{stub.port}", allow_network: true)
    assert {:ok, @sequence} = Reference.fetch(open, "sq0", @md5)
  end

  test "refget does not return a body that fails the checksum" do
    stub = RefgetStub.start(200, "GGGGGGGG")
    on_exit(fn -> RefgetStub.stop(stub) end)

    {:ok, provider} =
      Refget.new("http://127.0.0.1:#{stub.port}", allow_network: true)

    assert {:error, error} = Reference.fetch(provider, "sq0", @md5)
    assert error.reason == :reference_checksum_mismatch
    refute bases?(error)
    refute inspect(error) =~ "GGGGGGGG"
  end

  test "refget reports a missing sequence without the response body" do
    stub = RefgetStub.start(404, "secret-body")
    on_exit(fn -> RefgetStub.stop(stub) end)

    {:ok, provider} =
      Refget.new("http://127.0.0.1:#{stub.port}", allow_network: true)

    assert {:error, error} = Reference.fetch(provider, "sq0", @md5)
    assert error.reason == :reference_missing
    refute inspect(error) =~ "secret-body"
  end

  test "inspection records slice reference flags and does not fetch" do
    {:ok, pid} = Agent.start_link(fn -> 0 end)
    spy = %Counting{pid: pid, sequence: @sequence, md5: @md5}
    raw = :crypto.hash(:md5, @sequence)

    external = write_temp!(TinyCram.slice_file(raw, -1))
    embedded = write_temp!(TinyCram.slice_file(raw, 7))
    free = write_temp!(TinyCram.slice_file(<<0::128>>, -1))

    assert {:ok, external_slice} = only_slice(external, spy)
    assert external_slice.external_reference
    assert external_slice.embedded_reference_id == -1

    assert {:ok, embedded_slice} = only_slice(embedded, spy)
    refute embedded_slice.external_reference
    assert embedded_slice.embedded_reference_id == 7

    assert {:ok, free_slice} = only_slice(free, spy)
    refute free_slice.external_reference
    assert free_slice.reference_md5 == <<0::128>>

    assert Agent.get(pid, & &1) == 0
  end

  test "a truncated slice header fails closed in strict mode and warns in permissive mode" do
    payload = binary_part(TinyCram.slice_bytes(<<0::128>>), 0, 4)
    bytes = TinyCram.raw_block_file(2, payload)
    path = write_temp!(bytes)

    assert {:ok, strict} = CRAM.open(path)
    assert {:error, error} = CRAM.info(strict)
    assert error.reason == :truncated
    :ok = CRAM.close(strict)

    assert {:ok, handle} = CRAM.open(path, mode: :permissive)
    assert {:ok, containers} = CRAM.containers(handle)
    [container | _] = Enum.to_list(containers)
    assert Enum.any?(container.warnings, &(&1.reason == :bad_slice_header))
    :ok = CRAM.close(handle)
  end

  test "declared reference size above the cap fails before the bases are returned", %{dir: dir} do
    path = Path.join(dir, "long.fa")
    File.write!(path, ">sq0\n" <> String.duplicate("A", 50) <> "\n")
    {:ok, provider} = Local.new(path, max_sequence_bytes: 16)
    assert {:error, error} = Reference.fetch(provider, "sq0", String.duplicate("a", 32))
    assert error.reason == :allocation_limit
    refute bases?(error)
  end

  defp only_slice(path, provider) do
    with {:ok, handle} <- CRAM.open(path, reference: provider),
         {:ok, _info} <- CRAM.info(handle),
         {:ok, stream} <- CRAM.containers(handle) do
      slice =
        stream
        |> Enum.flat_map(& &1.blocks)
        |> Enum.find_value(& &1.slice)

      :ok = CRAM.close(handle)
      {:ok, slice}
    end
  end

  defp write_temp!(bytes) do
    path = Path.join(System.tmp_dir!(), "cram-slice-#{System.unique_integer([:positive])}.cram")
    File.write!(path, bytes)
    path
  end

  defp bases?(%CRAM.Error{} = error) do
    text = inspect(error)
    String.contains?(text, @sequence) or String.contains?(text, "GGGGGGGG")
  end
end
