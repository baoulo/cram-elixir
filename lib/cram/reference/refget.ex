defmodule CRAM.Reference.Refget do
  @moduledoc """
  Optional GA4GH Refget sequence fetch.

  `allow_network` must be true. The default is false, and `CRAM.open/2` does
  not build this provider. The response body is returned only after its MD5
  matches the requested checksum. The body is not placed in the error.
  """

  alias CRAM.Error
  alias CRAM.Reference.MD5

  @behaviour CRAM.ReferenceProvider

  defstruct [:base_url, allow_network: false]

  @typedoc """
  A Refget base URL.

    * `:base_url` — sequence endpoint prefix, without a trailing slash
    * `:allow_network` — false until the caller opts in. The default is false

      iex> {:ok, client} = CRAM.Reference.Refget.new("http://127.0.0.1:9/")
      iex> client.allow_network
      false
  """
  @type t :: %__MODULE__{base_url: String.t(), allow_network: boolean()}

  @doc """
  Build a Refget client.

  `base_url` is a string. A trailing slash is removed. `opts` may include
  `:allow_network`, which must be a boolean and defaults to false. Returns
  `{:ok, client}`. A non-boolean flag is `reason: :invalid_range`. Does not
  connect.

      iex> {:ok, client} = CRAM.Reference.Refget.new("http://127.0.0.1:9/", allow_network: false)
      iex> client.base_url
      "http://127.0.0.1:9"
      iex> {:error, error} = CRAM.Reference.Refget.new("http://127.0.0.1:9", allow_network: "yes")
      iex> error.reason
      :invalid_range
  """
  @spec new(String.t(), keyword()) :: {:ok, t()} | {:error, Error.t()}
  def new(base_url, opts \\ []) when is_binary(base_url) do
    allow = Keyword.get(opts, :allow_network, false)

    if is_boolean(allow) do
      {:ok, %__MODULE__{base_url: String.trim_trailing(base_url, "/"), allow_network: allow}}
    else
      {:error, Error.new(reason: :invalid_range, detail: "allow_network must be boolean")}
    end
  end

  @doc """
  Fetch `name` from Refget when the network is allowed.

  `expected_md5` must be 32 hex digits. With `allow_network: false`, returns
  `reason: :network_disabled` and does not connect. With the network allowed,
  the body is returned only after its MD5 matches. A mismatch is
  `reason: :reference_checksum_mismatch`. The body is not placed on the error.

      iex> {:ok, client} = CRAM.Reference.Refget.new("http://127.0.0.1:9")
      iex> {:error, error} = CRAM.Reference.Refget.fetch(client, "sq0", "be19336b7e15968f7ac7dc82493d9cd8")
      iex> error.reason
      :network_disabled
  """
  @impl true
  def fetch(%__MODULE__{allow_network: false}, name, expected_md5) do
    {:error,
     Error.new(
       reason: :network_disabled,
       detail: "network reference retrieval is disabled",
       data: %{name: name, expected_md5: clip(expected_md5)}
     )}
  end

  def fetch(%__MODULE__{} = provider, name, expected_md5) do
    with :ok <- hex_checksum(name, expected_md5),
         {:ok, body} <- get(provider, expected_md5, name) do
      actual = MD5.hex(body)

      if actual == String.downcase(expected_md5) do
        {:ok, MD5.normalize(body)}
      else
        {:error,
         Error.new(
           reason: :reference_checksum_mismatch,
           detail: "reference service returned bytes that do not match the checksum",
           data: %{name: name, expected_md5: String.downcase(expected_md5), actual_md5: actual}
         )}
      end
    end
  end

  defp get(provider, expected_md5, name) do
    url = String.to_charlist(provider.base_url <> "/sequence/" <> String.downcase(expected_md5))
    _ = Application.ensure_all_started(:ssl)
    _ = Application.ensure_all_started(:inets)

    case :httpc.request(:get, {url, []}, [timeout: 5_000, autoredirect: false],
           body_format: :binary
         ) do
      {:ok, {{_version, 200, _reason}, _headers, body}} when is_binary(body) ->
        {:ok, body}

      {:ok, {{_version, status, _reason}, _headers, _body}} ->
        {:error,
         Error.new(
           reason: :reference_missing,
           detail: "reference service did not return the sequence",
           data: %{name: name, expected_md5: String.downcase(expected_md5), status: status}
         )}

      {:error, _reason} ->
        {:error,
         Error.new(
           reason: :reference_missing,
           detail: "reference service could not be reached",
           data: %{name: name, expected_md5: String.downcase(expected_md5)}
         )}
    end
  end

  defp hex_checksum(name, expected) do
    if MD5.valid_hex?(expected) do
      :ok
    else
      {:error,
       Error.new(
         reason: :reference_checksum_mismatch,
         detail: "reference checksum is not 32 hex digits",
         data: %{name: name, expected_md5: clip(expected)}
       )}
    end
  end

  defp clip(md5) when is_binary(md5) and byte_size(md5) <= 64, do: md5
  defp clip(_md5), do: nil
end
