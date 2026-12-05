defmodule TinyCram do
  @moduledoc false

  # Deterministic synthetic CRAM 3.0 bytes. No patient-derived sequence.
  # Reference name `sq0`, bases `TTCACCCA` only inside the MD5, not as a stored read.

  @eof <<
    0x0F,
    0x00,
    0x00,
    0x00,
    0xFF,
    0xFF,
    0xFF,
    0xFF,
    0x0F,
    0xE0,
    0x45,
    0x4F,
    0x46,
    0x00,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x05,
    0xBD,
    0xD9,
    0x4F,
    0x00,
    0x01,
    0x00,
    0x06,
    0x06,
    0x01,
    0x00,
    0x01,
    0x00,
    0x01,
    0x00,
    0xEE,
    0x63,
    0x01,
    0x4B
  >>

  def eof, do: @eof

  def file_id, do: "cram-elixir-fixture!"

  def reference, do: "TTCACCCA"

  def header_text do
    md5 = Base.encode16(:crypto.hash(:md5, reference()), case: :lower)
    "@HD\tVN:1.6\tSO:unsorted\n@SQ\tSN:sq0\tLN:8\tM5:#{md5}\n"
  end

  def layout do
    definition = <<"CRAM", 3, 0, file_id()::binary>>
    {header, crc_offset} = header_container()
    data1 = data_container(0)
    data2 = data_container(1)
    binary = IO.iodata_to_binary([definition, header, data1, data2, @eof])
    header_end = byte_size(definition) + byte_size(header)

    %{
      binary: binary,
      header_end: header_end,
      second_data_offset: header_end + byte_size(data1),
      crc_offset: byte_size(definition) + crc_offset
    }
  end

  def bytes, do: layout().binary

  def gzip_bytes do
    text = header_text()
    plain = <<byte_size(text)::little-signed-32, text::binary>>
    payload = :zlib.gzip(plain)
    block = block(1, 0, 0, payload, byte_size(plain))

    container =
      container(%{ref: -1, start: 0, span: 0, records: 0, counter: 0, bases: 0, blocks: 1}, block)

    IO.iodata_to_binary([<<"CRAM", 3, 1, file_id()::binary>>, container, @eof])
  end

  def huge_raw_bytes do
    declared = 2_000_000_000
    block = block(0, 4, 1, <<>>, declared)

    container =
      container(%{ref: -1, start: 0, span: 0, records: 0, counter: 0, bases: 0, blocks: 1}, block)

    IO.iodata_to_binary([<<"CRAM", 3, 0, file_id()::binary>>, container, @eof])
  end

  def huge_landmark_bytes do
    body = <<>>

    prefix =
      IO.iodata_to_binary([
        <<byte_size(body)::little-signed-32>>,
        itf8(-1),
        itf8(0),
        itf8(0),
        itf8(0),
        ltf8(0),
        ltf8(0),
        itf8(0),
        itf8(1_000_000)
      ])

    IO.iodata_to_binary([<<"CRAM", 3, 0, file_id()::binary>>, prefix])
  end

  def version_bytes(major, minor) do
    <<"CRAM", major, minor, file_id()::binary>>
  end

  def slice_bytes(md5, embedded \\ -1) when is_binary(md5) and byte_size(md5) == 16 do
    IO.iodata_to_binary([
      itf8(0),
      itf8(0),
      itf8(8),
      itf8(1),
      ltf8(0),
      itf8(1),
      itf8(1),
      itf8(embedded),
      md5
    ])
  end

  def slice_file(md5, embedded \\ -1) do
    raw_block_file(2, slice_bytes(md5, embedded))
  end

  def raw_block_file(type, payload) do
    block = block(0, type, 0, payload, byte_size(payload))

    container =
      container(%{ref: 0, start: 0, span: 8, records: 1, counter: 0, bases: 8, blocks: 1}, block)

    IO.iodata_to_binary([<<"CRAM", 3, 0, file_id()::binary>>, container, @eof])
  end

  defp header_container do
    text = header_text()
    plain = <<byte_size(text)::little-signed-32, text::binary>>
    block = block(0, 0, 0, plain, byte_size(plain))

    {binary, crc_offset} =
      container_with_crc_offset(
        %{ref: -1, start: 0, span: 0, records: 0, counter: 0, bases: 0, blocks: 1},
        block
      )

    {binary, crc_offset}
  end

  defp data_container(counter) do
    payload = <<1, 0, 1, 0, 1, 0>>
    block = block(0, 1, 0, payload, byte_size(payload))

    container(
      %{ref: -1, start: 0, span: 0, records: 0, counter: counter, bases: 0, blocks: 1},
      block
    )
  end

  defp container(fields, block) do
    {binary, _crc} = container_with_crc_offset(fields, block)
    binary
  end

  defp container_with_crc_offset(fields, block) do
    body = IO.iodata_to_binary(block)

    prefix =
      IO.iodata_to_binary([
        <<byte_size(body)::little-signed-32>>,
        itf8(fields.ref),
        itf8(fields.start),
        itf8(fields.span),
        itf8(fields.records),
        ltf8(fields.counter),
        ltf8(fields.bases),
        itf8(fields.blocks),
        itf8(0)
      ])

    crc_offset = byte_size(prefix) + 3
    crc = <<:erlang.crc32(prefix)::little-unsigned-32>>
    {prefix <> crc <> body, crc_offset}
  end

  defp block(method, type, id, payload, raw_size) do
    covered =
      IO.iodata_to_binary([
        <<method, type>>,
        itf8(id),
        itf8(byte_size(payload)),
        itf8(raw_size),
        payload
      ])

    covered <> <<:erlang.crc32(covered)::little-unsigned-32>>
  end

  defp itf8(value), do: CRAM.Itf8.encode!(value)
  defp ltf8(value), do: CRAM.Ltf8.encode!(value)
end
