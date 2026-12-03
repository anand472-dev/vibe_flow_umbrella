defmodule Vf.Interrupt do
  @moduledoc """
  The interrupt flag of one `vf` run (design/ARCHITECTURE.md §4).

  The first interrupt sets the flag, so the run can stop at its next safe point. A second
  interrupt halts the VM at once with status 130. The Erlang VM does not let an application
  handle SIGINT, so the signal reaches this process only through `interrupt/1`, which the
  caller makes when it sees the signal. The halt is a function given at start, so tests
  never halt the VM.
  """

  use GenServer

  @halt_status 130

  @doc """
  Starts the interrupt flag. The options are `:name` (default `#{inspect(__MODULE__)}`) and
  `:halt`, the function that halts the VM (default `System.halt/1`).
  """
  def start_link(opts \\ []) do
    halt = Keyword.get(opts, :halt, &System.halt/1)
    GenServer.start_link(__MODULE__, halt, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Records one interrupt. The first returns `:interrupted`. The second halts with 130."
  @spec interrupt(GenServer.server()) :: :interrupted | :halted
  def interrupt(server \\ __MODULE__), do: GenServer.call(server, :interrupt)

  @doc "Returns whether an interrupt has been recorded."
  @spec interrupted?(GenServer.server()) :: boolean()
  def interrupted?(server \\ __MODULE__), do: GenServer.call(server, :interrupted?)

  @doc "Returns how many interrupts have been recorded. The second one halts the VM."
  @spec count(GenServer.server()) :: non_neg_integer()
  def count(server \\ __MODULE__), do: GenServer.call(server, :count)

  @impl true
  def init(halt), do: {:ok, %{count: 0, halt: halt}}

  @impl true
  def handle_call(:interrupt, _from, %{count: 0} = state) do
    {:reply, :interrupted, %{state | count: 1}}
  end

  def handle_call(:interrupt, _from, %{halt: halt} = state) do
    halt.(@halt_status)
    {:reply, :halted, %{state | count: state.count + 1}}
  end

  def handle_call(:interrupted?, _from, state) do
    {:reply, state.count > 0, state}
  end

  def handle_call(:count, _from, state), do: {:reply, state.count, state}
end
