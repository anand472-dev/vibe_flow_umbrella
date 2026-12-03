defmodule Vf.Telemetry.Collector do
  @moduledoc """
  Collects the spans, logs and metrics of one `vf` run (design/ARCHITECTURE.md §4).

  It keeps the events in the order they arrive and exports nothing. An exporter belongs to
  vf_delivery, which is not built yet.
  """

  use GenServer

  @kinds [:span, :log, :metric]

  @doc "Starts the collector. The option `:name` defaults to `#{inspect(__MODULE__)}`."
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "Records one event of kind `:span`, `:log` or `:metric`."
  @spec record(GenServer.server(), :span | :log | :metric, term()) :: :ok
  def record(server \\ __MODULE__, kind, data) when kind in @kinds do
    GenServer.cast(server, {:record, kind, data})
  end

  @doc "Returns the recorded events, oldest first, as `{kind, data}` pairs."
  @spec events(GenServer.server()) :: [{:span | :log | :metric, term()}]
  def events(server \\ __MODULE__), do: GenServer.call(server, :events)

  @impl true
  def init(:ok), do: {:ok, []}

  @impl true
  def handle_cast({:record, kind, data}, events), do: {:noreply, [{kind, data} | events]}

  @impl true
  def handle_call(:events, _from, events), do: {:reply, Enum.reverse(events), events}
end
