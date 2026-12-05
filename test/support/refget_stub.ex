defmodule RefgetStub do
  @moduledoc false

  def start(status, body) when is_integer(status) and is_binary(body) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, packet: :raw, active: false, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    parent = self()

    pid =
      spawn_link(fn ->
        send(parent, :listening)
        accept(listen, status, body)
      end)

    receive do
      :listening -> :ok
    after
      1_000 -> raise "refget stub did not start"
    end

    %{port: port, pid: pid, listen: listen}
  end

  def stop(%{listen: listen, pid: pid}) do
    Process.unlink(pid)
    Process.exit(pid, :kill)
    :gen_tcp.close(listen)
    :ok
  end

  defp accept(listen, status, body) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        respond(socket, status, body)
        accept(listen, status, body)

      {:error, :closed} ->
        :ok

      {:error, _reason} ->
        :ok
    end
  end

  defp respond(socket, status, body) do
    _ = read_request(socket, "")

    reason = if status == 200, do: "OK", else: "Not Found"

    payload =
      "HTTP/1.1 #{status} #{reason}\r\nContent-Length: #{byte_size(body)}\r\nConnection: close\r\n\r\n" <>
        body

    :gen_tcp.send(socket, payload)
    :gen_tcp.close(socket)
  end

  defp read_request(socket, acc) do
    if String.contains?(acc, "\r\n\r\n") do
      acc
    else
      case :gen_tcp.recv(socket, 0, 2_000) do
        {:ok, data} -> read_request(socket, acc <> data)
        {:error, _reason} -> acc
      end
    end
  end
end
