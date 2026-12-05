fixture = "test/fixtures/decode/no_ref.cram"
bytes = File.read!(fixture)

{:ok, handle} = CRAM.open(fixture)
{:ok, records} = CRAM.read(handle)
:ok = CRAM.close(handle)

lock = File.read!("native/cram_nif/Cargo.lock")

noodles =
  case Regex.run(~r/name = "noodles-cram"\nversion = "([^"]+)"/, lock) do
    [_, version] -> version
    _other -> "unknown"
  end

{rustc, _} = System.cmd("rustc", ["--version"])

samtools =
  case System.find_executable("samtools") do
    nil ->
      "not found"

    path ->
      {out, 0} = System.cmd(path, ["--version"])
      out |> String.split("\n", trim: true) |> Enum.take(2) |> Enum.join("; ")
  end

IO.puts("CRAM benchmark harness")
IO.puts("status: measured")
IO.puts("fixture: #{fixture}")
IO.puts("fixture_bytes: #{byte_size(bytes)}")
IO.puts("record_count: #{length(records)}")
IO.puts("elixir: #{System.version()}")
IO.puts("otp: #{:erlang.system_info(:otp_release)}")
IO.puts("architecture: #{:erlang.system_info(:system_architecture)}")
IO.puts("schedulers: #{:erlang.system_info(:schedulers)}")
IO.puts("wordsize: #{:erlang.system_info(:wordsize)}")
IO.puts("rustc: #{String.trim(rustc)}")
IO.puts("noodles-cram: #{noodles}")
IO.puts("samtools: #{samtools}")

before = :erlang.memory(:total)
{:ok, once} = CRAM.open(fixture)
{:ok, _} = CRAM.read(once)
:ok = CRAM.close(once)
IO.puts("one_read_total_memory_delta_bytes: #{:erlang.memory(:total) - before}")

Benchee.run(
  %{
    "info" => fn ->
      {:ok, opened} = CRAM.open(fixture)
      {:ok, _} = CRAM.info(opened)
      :ok = CRAM.close(opened)
    end,
    "read" => fn ->
      {:ok, opened} = CRAM.open(fixture)
      {:ok, _} = CRAM.read(opened)
      :ok = CRAM.close(opened)
    end
  },
  time: 1,
  warmup: 0.2,
  memory_time: 1
)
