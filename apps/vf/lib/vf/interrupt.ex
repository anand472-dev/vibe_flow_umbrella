defmodule Vf.Interrupt do
  @moduledoc """
  The interrupt flag of one `vf` run (design/ARCHITECTURE.md §4).

  The first interrupt sets the flag, so the run can stop at its next safe point. A second
  interrupt runs the registered cleanups, in the order they were registered, and then halts the
  VM with status 130. A cleanup that a run registers releases what the run holds, such as the
  writer lock of the spool, before the halt. The Erlang VM does not let an application handle
  SIGINT, so the signal reaches this process only through `interrupt/1`, which the caller makes
  when it sees the signal. The halt is a function given at start, so tests never halt the VM.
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

  @doc """
  Registers `cleanup`, a function of no arguments, to run before a second interrupt halts the VM.
  It returns a reference for `unregister_cleanup/2`. A first interrupt does not run it.
  """
  @spec register_cleanup(GenServer.server(), (-> any())) :: reference()
  def register_cleanup(server \\ __MODULE__, cleanup) when is_function(cleanup, 0) do
    GenServer.call(server, {:register_cleanup, cleanup})
  end

  @doc """
  Removes the cleanup that `register_cleanup/2` returned `ref` for. It returns `true` when the
  cleanup was still registered, and `false` when a second interrupt has already run it.
  """
  @spec unregister_cleanup(GenServer.server(), reference()) :: boolean()
  def unregister_cleanup(server \\ __MODULE__, ref) do
    GenServer.call(server, {:unregister_cleanup, ref})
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
  def init(halt), do: {:ok, %{count: 0, halt: halt, cleanups: []}}

  @impl true
  def handle_call(:interrupt, _from, %{count: 0} = state) do
    {:reply, :interrupted, %{state | count: 1}}
  end

  # The halt runs even when a cleanup fails, so a second interrupt always ends the VM.
  def handle_call(:interrupt, _from, %{halt: halt} = state) do
    try do
      state.cleanups
      |> Enum.reverse()
      |> Enum.each(fn {_ref, cleanup} -> cleanup.() end)
    after
      halt.(@halt_status)
    end

    {:reply, :halted, %{state | count: state.count + 1, cleanups: []}}
  end

  def handle_call(:interrupted?, _from, state) do
    {:reply, state.count > 0, state}
  end

  def handle_call(:count, _from, state), do: {:reply, state.count, state}

  def handle_call({:register_cleanup, cleanup}, _from, state) do
    ref = make_ref()
    {:reply, ref, %{state | cleanups: [{ref, cleanup} | state.cleanups]}}
  end

  def handle_call({:unregister_cleanup, ref}, _from, state) do
    case List.keytake(state.cleanups, ref, 0) do
      {_entry, cleanups} -> {:reply, true, %{state | cleanups: cleanups}}
      nil -> {:reply, false, state}
    end
  end
end
