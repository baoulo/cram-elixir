defmodule Mix.Tasks.Cram.Info do
  @moduledoc """
  Print CRAM metadata without decoding alignment records.

      mix cram.info path.cram

  The task reports the version, file id, reference sequences named in the SAM
  header, container count, and block compression methods. It does not print
  sequence bases.
  """

  use Mix.Task

  @shortdoc "Print CRAM metadata without decoding records"

  @doc """
  Print metadata for one path.

  `args` is `["path.cram"]`. Returns `:ok` after printing the version, file
  id, reference names, container count, and block methods. No arguments, or
  a path that cannot be opened, prints a message and exits `{:shutdown, 1}`.
  Sequence bases are not printed.

      iex> Mix.Tasks.Cram.Info.run(["test/fixtures/tiny.cram"])
      :ok
  """
  @impl Mix.Task
  def run([path]) do
    case CRAM.open(path) do
      {:ok, handle} ->
        try do
          report(handle, path)
        after
          CRAM.close(handle)
        end

      {:error, error} ->
        Mix.shell().error(Exception.message(error))
        exit({:shutdown, 1})
    end
  end

  def run(_args) do
    Mix.shell().error("usage: mix cram.info path.cram")
    exit({:shutdown, 1})
  end

  defp report(handle, path) do
    case CRAM.info(handle) do
      {:ok, info} ->
        Mix.shell().info(format(info, path))
        :ok

      {:error, error} ->
        Mix.shell().error(Exception.message(error))
        exit({:shutdown, 1})
    end
  end

  defp format(info, path) do
    {major, minor} = info.version

    references =
      case info.reference_sequences do
        [] ->
          "  (none)"

        sequences ->
          Enum.map_join(sequences, "\n", fn sequence ->
            "  #{sequence.name}\tLN:#{sequence.length}\tM5:#{sequence.md5}"
          end)
      end

    methods = Enum.map_join(info.block_methods, ",", &Atom.to_string/1)

    """
    path: #{path}
    CRAM #{major}.#{minor}
    file_id: #{info.file_id_text}
    bytes: #{info.byte_size}
    supported: #{info.supported}
    containers: #{inspect(info.container_count)}
    eof: #{inspect(info.eof)}
    block_methods: #{methods}
    references:
    #{references}
    """
    |> String.trim_trailing()
  end
end
