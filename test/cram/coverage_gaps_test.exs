defmodule CRAM.CoverageGapsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias CRAM.Cursor
  alias CRAM.Error
  alias CRAM.FileDefinition
  alias CRAM.Handle
  alias CRAM.Header
  alias CRAM.Options
  alias CRAM.Reader
  alias CRAM.Reference.Cache
  alias CRAM.Reference.Local
  alias CRAM.SliceHeader
  alias CRAM.Source
  alias Mix.Tasks.Cram.Info
  alias Mix.Tasks.Cram.Tutorials

  @free "test/fixtures/decode/no_ref.cram"
  @md5 "be19336b7e15968f7ac7dc82493d9cd8"

  defmodule Spy do
    @moduledoc false
    defstruct [:pid]

    def fetch(%__MODULE__{pid: pid}, name, md5) do
      Agent.update(pid, &[{name, md5} | &1])
      {:error, Error.new(reason: :reference_missing, data: %{name: name})}
    end
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "cram-gaps-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    {:ok, dir: dir}
  end

  test "inspect, start/3, and a closed handle" do
    {:ok, source} = Source.open({:binary, TinyCram.bytes()})
    {:ok, definition} = FileDefinition.read(source)
    {:ok, options} = Options.parse([])
    {:ok, handle} = Handle.start(source, definition, options)

    assert inspect(handle) =~ "#CRAM.Handle<"
    assert Handle.state!(handle).reference == nil
    assert :ok = Handle.close(handle)
    assert_raise Error, ~r/closed/, fn -> Handle.state!(handle) end
  end

  test "a closed source is returned unchanged by the file definition reader" do
    {:ok, source} = Source.open({:binary, TinyCram.bytes()})
    {:ok, closed} = Source.close(source)
    assert {:error, %Error{reason: :closed}} = FileDefinition.read(closed)
  end

  test "the SAM header keeps read groups, programs, comments, and unknown lines" do
    text = """
    @HD\tVN:1.6\tSO:unsorted\tnotag
    @SQ\tSN:sq0\tLN:8\tM5:#{@md5}
    @RG\tID:g1
    @PG\tID:p1
    @CO\ta note
    @XX\tkept
    """

    assert {:ok, header} = Header.parse(text)
    assert header.read_groups == [%{"ID" => "g1"}]
    assert header.programs == [%{"ID" => "p1"}]
    assert header.comments == ["a note"]
    assert header.other == ["@XX\tkept"]
    assert header.sort_order == "unsorted"
  end

  test "gzip inflate reports a bad stream, a size cap, and a continued stream" do
    assert {:error, :bad_gzip} = CRAM.Gzip.gunzip(<<1, 2, 3, 4>>, 100)

    plain = String.duplicate("A", 50_000)
    gzip = :zlib.gzip(plain)
    assert {:ok, ^plain} = CRAM.Gzip.gunzip(gzip, byte_size(plain))
    assert {:error, :allocation_limit} = CRAM.Gzip.gunzip(gzip, 64)
  end

  test "the cursor rejects oversized and negative reads and short or failed fills" do
    cursor = cursor("abcd", 4)
    assert {:error, %Error{reason: :allocation_limit}} = Cursor.take(cursor, 5)
    assert {:error, %Error{reason: :invalid_range}} = Cursor.take(cursor, -1)

    short = cursor("ab", 8, fn _offset, _length -> {:ok, "a"} end)
    assert {:error, %Error{reason: :truncated}} = Cursor.take(short, 4)

    failed =
      cursor("ab", 8, fn _offset, _length ->
        {:error, Error.new(reason: :io, detail: "disk")}
      end)

    assert {:error, %Error{reason: :io, detail: "disk"}} = Cursor.take(failed, 2)

    blank =
      cursor("", 8, fn _offset, _length ->
        {:error, Error.new(reason: :io, detail: "unset")}
      end)

    assert {:error, %Error{reason: :io, offset: 0}} = Cursor.take_itf8(blank)
  end

  test "each LTF-8 prefix width is read from the cursor" do
    values = [
      0,
      0x80,
      0x4000,
      0x20_0000,
      0x1000_0000,
      0x8_0000_0000,
      0x400_0000_0000,
      0x2_0000_0000_0000,
      0x100_0000_0000_0000
    ]

    for value <- values do
      encoded = CRAM.Ltf8.encode!(value)
      assert {:ok, ^value, _cursor} = Cursor.take_ltf8(cursor(encoded, 16))
    end
  end

  test "slice headers reject a short counter, a short content id, and a short MD5" do
    assert {:error, %Error{reason: :truncated, detail: "slice header ended early"}} =
             SliceHeader.parse(
               CRAM.Itf8.encode!(0) <>
                 CRAM.Itf8.encode!(1) <> CRAM.Itf8.encode!(8) <> CRAM.Itf8.encode!(1)
             )

    one_id =
      CRAM.Itf8.encode!(0) <>
        CRAM.Itf8.encode!(1) <>
        CRAM.Itf8.encode!(8) <>
        CRAM.Itf8.encode!(1) <>
        CRAM.Ltf8.encode!(0) <>
        CRAM.Itf8.encode!(1) <>
        <<0x80>>

    assert {:error, %Error{reason: :truncated}} = SliceHeader.parse(one_id)

    short_md5 =
      CRAM.Itf8.encode!(0) <>
        CRAM.Itf8.encode!(1) <>
        CRAM.Itf8.encode!(8) <>
        CRAM.Itf8.encode!(1) <>
        CRAM.Ltf8.encode!(0) <>
        CRAM.Itf8.encode!(0) <>
        CRAM.Itf8.encode!(-1) <>
        <<1, 2, 3, 4>>

    assert {:error, %Error{detail: "slice header MD5 is short"}} = SliceHeader.parse(short_md5)

    negative =
      CRAM.Itf8.encode!(0) <>
        CRAM.Itf8.encode!(1) <> CRAM.Itf8.encode!(8) <> CRAM.Itf8.encode!(-1)

    assert {:error, %Error{detail: "slice record count is negative"}} =
             SliceHeader.parse(negative)
  end

  test "container and block malformations fail closed, and a bad block CRC is a warning" do
    assert {:error, %Error{detail: "container length is negative"}} =
             info(wrapped(<<255, 255, 255, 255>>))

    assert {:error, %Error{detail: "record count is negative"}} =
             info(wrapped(container(fields(records: -1), <<>>)))

    assert {:error, %Error{detail: "landmark count is negative"}} =
             info(wrapped(container(fields(landmarks: -1), <<>>)))

    assert {:error, %Error{detail: "container ended before all blocks"}} =
             info(wrapped(container(fields(blocks: 1), <<>>)))

    assert {:error, %Error{detail: "block header ended early"}} =
             info(wrapped(container(fields(blocks: 1), <<0>>)))

    assert {:error, %Error{detail: "block integer ended early"}} =
             info(wrapped(container(fields(blocks: 1), <<0, 0, 0x80>>)))

    truncated_size = <<0, 4, CRAM.Itf8.encode!(0)::binary, 0x80>>

    assert {:error, %Error{detail: "block integer ended early"}} =
             info(wrapped(container(fields(blocks: 1), truncated_size)))

    negative_size = <<0, 4, CRAM.Itf8.encode!(0)::binary, CRAM.Itf8.encode!(-1)::binary>>

    assert {:error, %Error{detail: "compressed size is negative"}} =
             info(wrapped(container(fields(blocks: 1), negative_size)))

    assert {:error, %Error{reason: :allocation_limit}} =
             info(wrapped(container(fields(), <<>>)), max_container_bytes: 4)

    assert {:error, %Error{detail: "SAM header block must be raw or gzip"}} =
             info(header_file(block(2, 0, 0, <<1, 2, 3, 4>>, 4)))

    assert {:error, %Error{detail: "SAM header block exceeds the configured maximum"}} =
             info(header_file(block(0, 0, 0, <<0, 0, 0, 0>>, 1_000)), max_header_bytes: 8)

    assert {:error, %Error{detail: "SAM header gzip payload is not valid"}} =
             info(header_file(block(1, 0, 0, <<1, 2, 3, 4>>, 4)))

    text = String.duplicate("A", 40)
    payload = <<byte_size(text)::little-signed-32, text::binary>>

    assert {:error, %Error{detail: "inflated SAM header exceeds the configured maximum"}} =
             info(header_file(block(1, 0, 0, :zlib.gzip(payload), 8)), max_header_bytes: 8)

    assert {:error, %Error{detail: "SAM header text length exceeds the configured maximum"}} =
             info(header_file(block(0, 0, 0, <<500::little-signed-32>>, 4)), max_header_bytes: 32)

    assert {:error, %Error{detail: "SAM header block is short"}} =
             info(header_file(block(0, 0, 0, <<1, 2>>, 2)))

    flipped = flip_crc(block(0, 0, 0, <<4, 0, 0, 0>>, 4))

    {:ok, handle} =
      CRAM.open({:binary, header_file(flipped)}, mode: :permissive)

    {:ok, stream} = CRAM.containers(handle)
    assert [container | _] = Enum.to_list(stream)
    assert Enum.any?(container.warnings, &(&1.reason == :bad_crc))
    assert :ok = CRAM.close(handle)
  end

  test "reader refuses CRAM 2.1 before walking containers" do
    {:ok, handle} = CRAM.open({:binary, TinyCram.version_bytes(2, 1)})
    assert {:error, %Error{reason: :unsupported_version}} = Reader.next(handle, 26)
    assert {:error, %Error{reason: :unsupported_version}} = Reader.containers(handle)
    assert :ok = CRAM.close(handle)
  end

  test "decode rejects bad limits, a closed handle, a binary without an index, and a missing MD5" do
    {:ok, handle} = CRAM.open(@free)

    assert {:error, %Error{detail: "batch_size must be a positive integer"}} =
             CRAM.read(handle, batch_size: 0)

    assert {:error, %Error{detail: "limit must be a non-negative integer"}} =
             CRAM.read(handle, limit: -1)

    assert {:error, %Error{detail: "region must be name:start-end or :unmapped"}} =
             CRAM.read(handle, region: 1)

    assert {:error, %Error{detail: "region start and end must be 1-based and ordered"}} =
             CRAM.read(handle, region: "sq0:0-1")

    assert {:error, %Error{detail: "region start and end must be 1-based and ordered"}} =
             CRAM.read(handle, region: "sq0:4-2")

    assert :ok = CRAM.close(handle)
    assert {:error, %Error{reason: :closed}} = CRAM.stream(handle)

    {:ok, binary} = CRAM.open({:binary, File.read!(@free)})
    assert {:error, %Error{reason: :index_missing}} = CRAM.read(binary, region: "sq0:1-1")
    assert :ok = CRAM.close(binary)

    {:ok, pid} = Agent.start_link(fn -> [] end)
    {:ok, bare} = CRAM.open({:binary, header_without_md5()}, reference: %Spy{pid: pid})
    assert {:ok, []} = CRAM.read(bare)
    assert Agent.get(pid, & &1) == []
    assert :ok = CRAM.close(bare)
  end

  test "reloading the NIF and a missing library both report success" do
    assert :ok = CRAM.Native.load_nif()
    assert :ok = CRAM.Native.load_nif(~c"/this/is/not/a/nif")
  end

  test "the cache reports a directory entry and a directory that cannot be written", %{dir: dir} do
    File.mkdir!(Path.join(dir, "readonly"))
    cache_dir = Path.join(dir, "cache")
    File.mkdir!(cache_dir)
    {:ok, cache} = Cache.new(cache_dir, :unused)

    assert {:error, %Error{data: %{expected_md5: nil}}} =
             Cache.fetch(cache, "sq0", String.duplicate("a", 80))

    assert {:error, %Error{data: %{expected_md5: nil}}} = Cache.fetch(cache, "sq0", 1)

    File.mkdir!(Path.join(cache_dir, @md5))
    {:ok, local} = Local.new("tutorials/fixtures/sq0.fa")
    {:ok, cache} = Cache.new(cache_dir, local)
    assert {:error, %Error{reason: :io}} = Cache.fetch(cache, "sq0", @md5)

    writable = Path.join(dir, "readonly")
    File.chmod!(writable, 0o555)
    {:ok, locked} = Cache.new(writable, local)

    assert {:error, %Error{reason: :io}} = Cache.fetch(locked, "sq0", @md5)
  after
    File.chmod!(Path.join(dir, "readonly"), 0o755)
  end

  test "mix cram.info prints an empty reference list and exits on bad input", %{dir: dir} do
    unsupported = Path.join(dir, "old.cram")
    File.write!(unsupported, TinyCram.version_bytes(2, 1))

    assert capture_io(fn ->
             assert :ok = Info.run([unsupported])
           end) =~ "(none)"

    assert capture_io(:stderr, fn ->
             assert catch_exit(Info.run([])) == {:shutdown, 1}
           end) =~ "usage"

    assert capture_io(:stderr, fn ->
             assert catch_exit(Info.run(["test/fixtures/missing.cram"])) == {:shutdown, 1}
           end) =~ "cram"

    bad = Path.join(dir, "bad.cram")
    File.write!(bad, flip_container_crc(TinyCram.bytes()))

    assert capture_io(:stderr, fn ->
             assert catch_exit(Info.run([bad])) == {:shutdown, 1}
           end) =~ "crc"
  end

  test "tutorial checks reject an empty directory and incomplete drafts", %{dir: dir} do
    assert_raise Mix.Error, ~r/no tutorial drafts/, fn -> Tutorials.run([dir]) end

    draft = Path.join(dir, "01-open.md")
    File.write!(draft, "no front matter")
    assert_raise Mix.Error, ~r/missing front matter/, fn -> Tutorials.run([dir]) end

    File.write!(draft, "---\nno close")
    assert_raise Mix.Error, ~r/not closed/, fn -> Tutorials.run([dir]) end

    File.write!(draft, front_matter("outline") <> "body\n")
    assert_raise Mix.Error, ~r/status must be draft or ready/, fn -> Tutorials.run([dir]) end

    File.write!(draft, front_matter("draft") <> "body\n")
    assert_raise Mix.Error, ~r/What can go wrong/, fn -> Tutorials.run([dir]) end

    File.write!(draft, front_matter("draft") <> "## What can go wrong\n")
    assert_raise Mix.Error, ~r/does not name a file/, fn -> Tutorials.run([dir]) end

    assert_raise Mix.Error, ~r/usage/, fn -> Tutorials.run(["a", "b"]) end
    assert :ok = Tutorials.run()
  end

  test "the refget stub finishes when the client drops and the listener closes" do
    stub = RefgetStub.start(200, "TTCACCCA")
    ref = Process.monitor(stub.pid)

    {:ok, socket} =
      :gen_tcp.connect({127, 0, 0, 1}, stub.port, [:binary, packet: :raw, active: false])

    :gen_tcp.close(socket)
    Process.sleep(50)
    :gen_tcp.close(stub.listen)
    assert_receive {:DOWN, ^ref, :process, _, _}, 1_000
  end

  defp cursor(bytes, max, read \\ nil) do
    read =
      read ||
        fn offset, length ->
          if offset >= byte_size(bytes) do
            {:error, Error.new(reason: :truncated, detail: "past the end")}
          else
            {:ok, binary_part(bytes, offset, min(length, byte_size(bytes) - offset))}
          end
        end

    Cursor.new(read, position: 0, max_read: max)
  end

  defp info(bytes, opts \\ []) do
    {:ok, handle} = CRAM.open({:binary, bytes}, opts)
    result = CRAM.info(handle)
    CRAM.close(handle)
    result
  end

  defp wrapped(container) do
    IO.iodata_to_binary([<<"CRAM", 3, 0, TinyCram.file_id()::binary>>, container])
  end

  defp header_file(block) do
    wrapped(container(fields(blocks: 1), block)) <> TinyCram.eof()
  end

  defp header_without_md5 do
    text = "@HD\tVN:1.6\tSO:unsorted\n@SQ\tSN:sq0\tLN:8\n"
    plain = <<byte_size(text)::little-signed-32, text::binary>>
    header_file(block(0, 0, 0, plain, byte_size(plain)))
  end

  defp fields(opts \\ []) do
    [
      CRAM.Itf8.encode!(Keyword.get(opts, :ref, -1)),
      CRAM.Itf8.encode!(Keyword.get(opts, :start, 0)),
      CRAM.Itf8.encode!(Keyword.get(opts, :span, 0)),
      CRAM.Itf8.encode!(Keyword.get(opts, :records, 0)),
      CRAM.Ltf8.encode!(Keyword.get(opts, :counter, 0)),
      CRAM.Ltf8.encode!(Keyword.get(opts, :bases, 0)),
      CRAM.Itf8.encode!(Keyword.get(opts, :blocks, 0)),
      CRAM.Itf8.encode!(Keyword.get(opts, :landmarks, 0))
    ]
  end

  defp container(header, body) do
    body = IO.iodata_to_binary(body)
    prefix = IO.iodata_to_binary([<<byte_size(body)::little-signed-32>>, header])
    prefix <> <<:erlang.crc32(prefix)::little-unsigned-32>> <> body
  end

  defp block(method, type, id, payload, raw_size) do
    covered =
      IO.iodata_to_binary([
        <<method, type>>,
        CRAM.Itf8.encode!(id),
        CRAM.Itf8.encode!(byte_size(payload)),
        CRAM.Itf8.encode!(raw_size),
        payload
      ])

    covered <> <<:erlang.crc32(covered)::little-unsigned-32>>
  end

  defp flip_crc(bytes) do
    size = byte_size(bytes) - 1
    <<rest::binary-size(^size), byte>> = bytes
    <<rest::binary, Bitwise.bxor(byte, 0xFF)>>
  end

  defp flip_container_crc(bytes) do
    offset = TinyCram.layout().crc_offset
    <<head::binary-size(^offset), byte, tail::binary>> = bytes
    <<head::binary, Bitwise.bxor(byte, 0xFF), tail::binary>>
  end

  defp front_matter(status) do
    keys =
      ~w(title abstract stage status date keywords prerequisites reading_time library_commit references)
      |> Enum.map_join("\n", fn
        "status" -> "status: #{status}"
        key -> "#{key}: value"
      end)

    "---\n#{keys}\n---\n"
  end
end
