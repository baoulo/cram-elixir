defmodule CRAM.FileDefinition do
  @moduledoc """
  The 26-byte CRAM file definition (CRAMv3 §6).

  Versions other than 3.0 and 3.1 are reported and not walked. CRAM 2.1 uses
  a different container layout; this struct only records the bytes.
  """

  @size 26

  defstruct [:major, :minor, :file_id]

  @typedoc """
  `{major, minor}` from the two version bytes.
  """
  @type version :: {non_neg_integer(), non_neg_integer()}

  @typedoc """
  The file definition.

    * `:major` — major version byte
    * `:minor` — minor version byte
    * `:file_id` — the 20 raw file-id bytes

      iex> %CRAM.FileDefinition{major: 3, minor: 0, file_id: "cram-elixir-fixture!"}.major
      3
  """
  @type t :: %__MODULE__{major: byte(), minor: byte(), file_id: binary()}

  @doc """
  Byte length of a file definition.

      iex> CRAM.FileDefinition.size()
      26
  """
  @spec size() :: 26
  def size, do: @size

  @doc """
  Read the definition at the start of `source`.

  Returns `{:ok, definition}` when the first 26 bytes start with `CRAM`.
  A shorter source is `reason: :truncated`. Any other 26 bytes are
  `reason: :bad_magic`. Does not raise.

      iex> {:ok, source} = CRAM.Source.open("test/fixtures/tiny.cram")
      iex> {:ok, definition} = CRAM.FileDefinition.read(source)
      iex> CRAM.FileDefinition.version(definition)
      {3, 0}
      iex> {:ok, closed} = CRAM.Source.close(source)
      iex> closed.closed
      true

      iex> {:ok, source} = CRAM.Source.open({:binary, String.duplicate("N", 26)})
      iex> {:error, error} = CRAM.FileDefinition.read(source)
      iex> error.reason
      :bad_magic
  """
  @spec read(CRAM.Source.t()) :: {:ok, t()} | {:error, CRAM.Error.t()}
  def read(source) do
    case CRAM.Source.read(source, 0, @size, @size) do
      {:ok, <<"CRAM", major, minor, file_id::binary-size(20)>>} ->
        {:ok, %__MODULE__{major: major, minor: minor, file_id: file_id}}

      {:ok, <<"CRAM", _rest::binary>>} ->
        {:error,
         CRAM.Error.new(
           path: source.path,
           offset: 0,
           reason: :truncated,
           detail: "file definition is short"
         )}

      {:ok, _other} ->
        {:error,
         CRAM.Error.new(
           path: source.path,
           offset: 0,
           reason: :bad_magic,
           detail: "file does not start with CRAM"
         )}

      {:error, %CRAM.Error{reason: :truncated} = error} ->
        {:error, %{error | detail: "file definition is short"}}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  `{major, minor}` from `definition`.

      iex> CRAM.FileDefinition.version(%CRAM.FileDefinition{major: 3, minor: 1, file_id: <<0::160>>})
      {3, 1}
  """
  @spec version(t()) :: version()
  def version(%__MODULE__{major: major, minor: minor}), do: {major, minor}

  @doc """
  True for CRAM 3.0 and 3.1.

  Other versions, including 2.1, are false. This does not raise.

      iex> CRAM.FileDefinition.supported?(%CRAM.FileDefinition{major: 3, minor: 0, file_id: <<0::160>>})
      true
      iex> CRAM.FileDefinition.supported?(%CRAM.FileDefinition{major: 2, minor: 1, file_id: <<0::160>>})
      false
  """
  @spec supported?(t()) :: boolean()
  def supported?(%__MODULE__{major: 3, minor: minor}) when minor in [0, 1], do: true
  def supported?(%__MODULE__{}), do: false

  @doc """
  Printable file id, or hex when the 20 bytes are not graphic ASCII.

  `definition` is a `%CRAM.FileDefinition{}`. The result is a display string.
  Callers that need the raw id use the `file_id` field. Does not raise.

      iex> definition = %CRAM.FileDefinition{major: 3, minor: 0, file_id: "cram-elixir-fixture!"}
      iex> CRAM.FileDefinition.display_id(definition)
      "cram-elixir-fixture!"
      iex> CRAM.FileDefinition.display_id(%{definition | file_id: <<0::160>>})
      "0000000000000000000000000000000000000000"
  """
  @spec display_id(t()) :: String.t()
  def display_id(%__MODULE__{file_id: file_id}) do
    if String.printable?(file_id) and not String.contains?(file_id, "\0") do
      file_id
    else
      Base.encode16(file_id, case: :lower)
    end
  end
end
