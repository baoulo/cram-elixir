defmodule CRAM.Info do
  @moduledoc """
  File-level description that does not include alignment records.

  `version` is `{major, minor}` from the file definition. `supported` is false
  for versions other than 3.0 and 3.1; container fields are then `nil` because
  those layouts are not walked.
  """

  defstruct [
    :version,
    :file_id,
    :file_id_text,
    :path,
    :byte_size,
    :supported,
    :container_count,
    :eof,
    :block_methods,
    :reference_sequences
  ]

  @typedoc """
  File summary from `CRAM.info/1`.

    * `:version` — `{major, minor}` from the file definition
    * `:file_id` — the raw 20 bytes
    * `:file_id_text` — printable form, or lower-case hex
    * `:path` — source path, or `nil` for a binary
    * `:byte_size` — size of the source
    * `:supported` — true only for CRAM 3.0 and 3.1
    * `:container_count` — containers walked, or `nil` when unsupported
    * `:eof` — whether the EOF container was present, or `nil` when unsupported
    * `:block_methods` — method atoms seen, such as `:raw` or `:gzip`
    * `:reference_sequences` — `%{name, length, md5}` maps from `@SQ`

      iex> %CRAM.Info{version: {3, 1}, supported: true, eof: true, container_count: 4}.supported
      true
  """
  @type t :: %__MODULE__{
          version: {non_neg_integer(), non_neg_integer()},
          file_id: binary(),
          file_id_text: String.t(),
          path: Path.t() | nil,
          byte_size: non_neg_integer(),
          supported: boolean(),
          container_count: non_neg_integer() | nil,
          eof: boolean() | nil,
          block_methods: [atom()],
          reference_sequences: [map()]
        }
end
