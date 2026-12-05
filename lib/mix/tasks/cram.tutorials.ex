defmodule Mix.Tasks.Cram.Tutorials do
  @moduledoc """
  Check the nine tutorial drafts.

      mix cram.tutorials

  The task requires front matter, a "What can go wrong" section, an ASCII
  layout under `tutorials/assets/`, and Elixir fences that parse and run.
  """

  use Mix.Task

  @shortdoc "Check tutorial drafts and run their Elixir fences"

  @required ~w(title abstract stage status date keywords prerequisites reading_time library_commit references)

  @doc """
  Check every `tutorials/0*.md` draft.

  `args` is `[]` or `[directory]`. The default directory is `tutorials`.
  Returns `:ok` after printing the draft count. Each draft must have its
  front matter, a "What can go wrong" section, an ASCII layout, and Elixir
  fences that run. No drafts raises `Mix.Error`. Any other arguments raise
  `Mix.Error`.

      iex> Mix.Tasks.Cram.Tutorials.run([])
      :ok
  """
  @impl Mix.Task
  def run(args \\ [])

  def run([]) do
    check_directory("tutorials")
  end

  def run([directory]) when is_binary(directory) do
    check_directory(directory)
  end

  def run(_args) do
    Mix.raise("usage: mix cram.tutorials [directory]")
  end

  defp check_directory(directory) do
    files = Path.wildcard(Path.join(directory, "0*.md"))

    case Enum.sort(files) do
      [] ->
        Mix.raise("no tutorial drafts found")

      found ->
        Enum.each(found, &check_file/1)
        Mix.shell().info("checked #{length(found)} tutorial drafts")
    end
  end

  defp check_file(path) do
    {raw, body} = split!(path, File.read!(path))
    require_keys(path, raw)
    require_status(path, raw)
    require_body(path, body)
    require_asset(path, body)
    body |> fences() |> Enum.each(&eval_fence(path, &1))
  end

  defp split!(path, "---\n" <> rest) do
    case String.split(rest, "\n---\n", parts: 2) do
      [raw, body] -> {raw, body}
      _other -> Mix.raise("#{path} front matter is not closed")
    end
  end

  defp split!(path, _text), do: Mix.raise("#{path} is missing front matter")

  defp require_keys(path, raw) do
    missing = Enum.reject(@required, &key?(raw, &1))
    if missing != [], do: Mix.raise("#{path} missing front matter: #{Enum.join(missing, ", ")}")
  end

  defp key?(raw, key), do: String.contains?(raw, "#{key}:")

  defp require_status(path, raw) do
    unless raw =~ ~r/^status: (draft|ready)$/m do
      Mix.raise("#{path} status must be draft or ready")
    end
  end

  defp require_body(path, body) do
    unless String.contains?(body, "## What can go wrong") do
      Mix.raise("#{path} is missing What can go wrong")
    end
  end

  defp require_asset(path, body) do
    case Regex.run(~r/tutorials\/assets\/[A-Za-z0-9._-]+/, body) do
      [asset] ->
        unless File.regular?(asset), do: Mix.raise("#{path} names missing asset #{asset}")

      _other ->
        Mix.raise("#{path} does not name a file under tutorials/assets/")
    end
  end

  defp fences(body) do
    ~r/```elixir\n(.*?)```/s
    |> Regex.scan(body, capture: :all_but_first)
    |> List.flatten()
  end

  defp eval_fence(_path, code) do
    source = String.trim(code)

    if source != "" do
      source
      |> Code.string_to_quoted!()
      |> Code.eval_quoted()
    end

    :ok
  end
end
