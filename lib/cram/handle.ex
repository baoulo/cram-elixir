defmodule CRAM.Handle do
  @moduledoc """
  An open CRAM source.

  The handle owns the file descriptor. Callers use `CRAM.open/2` and
  `CRAM.close/1`. Reads after close return
  `{:error, %CRAM.Error{reason: :closed}}`. The functions here are the
  process API used by `CRAM`, not the supported caller API.
  """

  use GenServer

  defstruct [:pid]

  @typedoc """
  An open file owned by a process.

    * `:pid` — the process that holds the descriptor

  Call `CRAM.open/2` and `CRAM.close/1`. The functions on this module are
  the process API.

      iex> %CRAM.Handle{pid: self()} |> then(&(&1.pid == self()))
      true
  """
  @type t :: %__MODULE__{pid: pid()}

  @doc false
  @spec start(CRAM.Source.t(), CRAM.FileDefinition.t(), CRAM.Options.t(), term()) ::
          {:ok, t()} | {:error, term()}
  def start(source, definition, options, reference \\ nil) do
    state = %{
      source: source,
      definition: definition,
      options: options,
      reference: reference,
      path: source.path,
      closed: false,
      max_offset: 0
    }

    case GenServer.start_link(__MODULE__, state) do
      {:ok, pid} ->
        {:ok, %__MODULE__{pid: pid}}

      {:error, reason} ->
        CRAM.Source.close(source)
        {:error, reason}
    end
  end

  @doc false
  @spec state!(t()) :: map()
  def state!(%__MODULE__{pid: pid}) do
    case call(pid, :state) do
      {:ok, state} -> state
      {:error, error} -> raise error
    end
  end

  @doc false
  @spec read(t(), non_neg_integer(), non_neg_integer()) ::
          {:ok, binary()} | {:error, CRAM.Error.t()}
  def read(%__MODULE__{pid: pid}, offset, length) do
    call(pid, {:read, offset, length})
  end

  @doc false
  @spec max_offset(t()) :: {:ok, non_neg_integer()} | {:error, CRAM.Error.t()}
  def max_offset(%__MODULE__{pid: pid}), do: call(pid, :max_offset)

  @doc false
  @spec close(t()) :: :ok | {:error, CRAM.Error.t()}
  def close(%__MODULE__{pid: pid}), do: call(pid, :close)

  @impl true
  def init(state) do
    Process.flag(:trap_exit, true)
    {:ok, state}
  end

  @impl true
  def handle_call(:close, _from, state) do
    close_source(state)
    {:stop, :normal, :ok, %{state | closed: true, source: nil}}
  end

  def handle_call(_message, _from, %{closed: true} = state) do
    {:reply, {:error, closed_error(state)}, state}
  end

  def handle_call(:state, _from, state), do: {:reply, {:ok, state}, state}

  def handle_call(:max_offset, _from, state), do: {:reply, {:ok, state.max_offset}, state}

  def handle_call({:read, offset, length}, _from, state) do
    reply = CRAM.Source.read(state.source, offset, length, state.options.max_container_bytes)
    {:reply, reply, track(state, offset, reply)}
  end

  @impl true
  def terminate(_reason, state), do: close_source(state)

  defp track(state, offset, {:ok, bin}) do
    %{state | max_offset: max(state.max_offset, offset + byte_size(bin))}
  end

  defp track(state, _offset, _error), do: state

  defp close_source(%{source: nil}), do: :ok

  defp close_source(%{source: source}) do
    CRAM.Source.close(source)
    :ok
  end

  defp closed_error(state) do
    CRAM.Error.new(path: state.path, reason: :closed, detail: "handle is closed")
  end

  defp call(pid, message) do
    GenServer.call(pid, message)
  catch
    :exit, _reason -> {:error, CRAM.Error.new(reason: :closed, detail: "handle is closed")}
  end

  defimpl Inspect do
    def inspect(handle, _opts), do: "#CRAM.Handle<#{inspect(handle.pid)}>"
  end
end
