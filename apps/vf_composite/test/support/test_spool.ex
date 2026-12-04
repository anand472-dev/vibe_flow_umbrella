defmodule Vf.Composite.TestSpool do
  @moduledoc """
  An in-memory `Vf.Pipeline.Spool` for the composite tests. Each batch goes to the test process as
  `{:batch, batch}`, so a test reads the events a run recorded.
  """

  @behaviour Vf.Pipeline.Spool

  @doc "Returns a handle that sends each batch to `pid`."
  @spec handle(pid()) :: map()
  def handle(pid \\ self()), do: %{pid: pid}

  @impl true
  def write_batch(%{pid: pid}, batch) do
    send(pid, {:batch, batch})
    :ok
  end
end
