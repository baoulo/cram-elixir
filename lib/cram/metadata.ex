defmodule CRAM.Metadata do
  @moduledoc """
  `CRAM.Info` plus the parsed SAM header.

  `header` is `nil` when the file version is not walked.
  """

  defstruct [:info, :header]

  @typedoc """
  `CRAM.metadata/1` result.

    * `:info` — the file summary
    * `:header` — the parsed SAM header, or `nil` when the version is not walked

      iex> %CRAM.Metadata{info: %CRAM.Info{version: {2, 1}, supported: false}, header: nil}.header
      nil
  """
  @type t :: %__MODULE__{info: CRAM.Info.t(), header: CRAM.Header.t() | nil}
end
