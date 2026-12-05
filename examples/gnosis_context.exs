# Prints a small CRAM metadata map. Gnosis is not imported or required.
#
#   mix run examples/gnosis_context.exs test/fixtures/tiny.cram

path = System.argv() |> List.first() || "test/fixtures/tiny.cram"

case CRAM.open(path) do
  {:ok, handle} ->
    try do
      case CRAM.export_context(handle) do
        {:ok, context} ->
          IO.inspect(context, label: "context")

        {:error, error} ->
          IO.puts(:stderr, Exception.message(error))
          System.halt(1)
      end
    after
      CRAM.close(handle)
    end

  {:error, error} ->
    IO.puts(:stderr, Exception.message(error))
    System.halt(1)
end
