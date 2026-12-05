defmodule CRAM.Reference.MD5 do
  @moduledoc """
  SAM reference checksum.

  The MD5 is taken over the sequence with ASCII whitespace removed and letters
  upper-cased. That is the `M5` rule used by SAM `@SQ` lines.
  """

  @doc """
  Upper-case `sequence` and remove whitespace, which is the SAM `M5` input.

  `sequence` is a binary. Returns the normalized binary. Does not raise.

      iex> CRAM.Reference.MD5.normalize("tt ca\\nccca")
      "TTCACCCA"
  """
  @spec normalize(binary()) :: binary()
  def normalize(sequence) when is_binary(sequence) do
    sequence
    |> String.replace(~r/[[:space:]]/u, "")
    |> String.upcase()
  end

  @doc """
  Lower-case hex MD5 of `normalize/1`.

  `sequence` is a binary. Returns 32 hex digits. Does not raise.

      iex> CRAM.Reference.MD5.hex("tt ca\\nccca")
      "be19336b7e15968f7ac7dc82493d9cd8"
  """
  @spec hex(binary()) :: String.t()
  def hex(sequence) when is_binary(sequence) do
    sequence
    |> normalize()
    |> then(&:crypto.hash(:md5, &1))
    |> Base.encode16(case: :lower)
  end

  @doc """
  True when `md5` is 32 hexadecimal digits.

  Any other term, including a shorter string, is false. Does not raise.

      iex> CRAM.Reference.MD5.valid_hex?("be19336b7e15968f7ac7dc82493d9cd8")
      true
      iex> CRAM.Reference.MD5.valid_hex?("nope")
      false
  """
  @spec valid_hex?(term()) :: boolean()
  def valid_hex?(md5) when is_binary(md5) and byte_size(md5) == 32 do
    String.match?(md5, ~r/\A[0-9a-fA-F]+\z/)
  end

  def valid_hex?(_md5), do: false
end
