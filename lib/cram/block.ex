defmodule CRAM.Block do
  @moduledoc """
  One CRAM block header and its compressed payload (CRAMv3 §8).

  The payload is the on-disk compressed bytes. This struct does not hold an
  inflated copy. `raw_size` is the declared uncompressed size.
  """

  alias CRAM.SliceHeader

  defstruct [
    :offset,
    :method,
    :method_name,
    :content_type,
    :content_type_name,
    :content_id,
    :compressed_size,
    :raw_size,
    :crc32,
    :crc32_ok,
    :data,
    slice: nil
  ]

  @typedoc """
  One block.

    * `:offset` — byte offset of the block header
    * `:method` — compression method byte
    * `:method_name` — `:raw`, `:gzip`, `:bzip2`, `:lzma`, `:rans4x8`,
      `:rans4x16`, `:adaptive_arithmetic`, `:fqzcomp`, `:name_tokenizer`,
      or `:unknown`
    * `:content_type` — content-type byte
    * `:content_type_name` — `:file_header`, `:compression_header`,
      `:slice_header`, `:external_data`, `:core_data`, or `:unknown`
    * `:content_id` — block content id
    * `:compressed_size` — payload size on disk
    * `:raw_size` — declared uncompressed size
    * `:crc32` — stored CRC32
    * `:crc32_ok` — whether the stored CRC matches the payload
    * `:data` — compressed payload
    * `:slice` — parsed slice header, or `nil` when this block is not one

      iex> %CRAM.Block{method: 1, method_name: :gzip, content_type: 0, content_type_name: :file_header, content_id: 0, compressed_size: 0, raw_size: 0, crc32: 0, crc32_ok: true, data: <<>>, offset: 0}.method_name
      :gzip
  """
  @type t :: %__MODULE__{
          offset: non_neg_integer(),
          method: non_neg_integer(),
          method_name: atom(),
          content_type: non_neg_integer(),
          content_type_name: atom(),
          content_id: integer(),
          compressed_size: non_neg_integer(),
          raw_size: non_neg_integer(),
          crc32: non_neg_integer(),
          crc32_ok: boolean(),
          data: binary(),
          slice: SliceHeader.t() | nil
        }

  @methods %{
    0 => :raw,
    1 => :gzip,
    2 => :bzip2,
    3 => :lzma,
    4 => :rans4x8,
    5 => :rans4x16,
    6 => :adaptive_arithmetic,
    7 => :fqzcomp,
    8 => :name_tokenizer
  }

  @content_types %{
    0 => :file_header,
    1 => :compression_header,
    2 => :slice_header,
    4 => :external_data,
    5 => :core_data
  }

  @doc """
  Name for a compression method byte.

  `byte` is an integer. Bytes 0 through 8 use the names in the type docs.
  Any other integer is `:unknown`. Does not raise.

      iex> CRAM.Block.method_name(1)
      :gzip
      iex> CRAM.Block.method_name(99)
      :unknown
  """
  @spec method_name(non_neg_integer()) :: atom()
  def method_name(byte) when is_integer(byte), do: Map.get(@methods, byte, :unknown)

  @doc """
  Name for a content-type byte.

  `byte` is an integer. Known values are 0, 1, 2, 4, and 5. There is no type
  3. Any other integer is `:unknown`. Does not raise.

      iex> CRAM.Block.content_type_name(0)
      :file_header
      iex> CRAM.Block.content_type_name(3)
      :unknown
  """
  @spec content_type_name(non_neg_integer()) :: atom()
  def content_type_name(byte) when is_integer(byte), do: Map.get(@content_types, byte, :unknown)

  @doc """
  True when `byte` is a method this library can name.

  False for any other integer, including a negative one. Does not raise.

      iex> CRAM.Block.known_method?(0)
      true
      iex> CRAM.Block.known_method?(99)
      false
  """
  @spec known_method?(non_neg_integer()) :: boolean()
  def known_method?(byte), do: Map.has_key?(@methods, byte)
end
