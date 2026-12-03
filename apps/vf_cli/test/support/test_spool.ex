defmodule Vf.CLI.TestSpool do
  @moduledoc """
  An in-memory `Vf.Pipeline.Spool` for the action tests, in the shape of the pipeline's own test
  spool. A batch goes to the test process as `{:batch, batch}`. A handle built with a reason refuses
  every batch with that reason, and sends nothing.
  """

  @behaviour Vf.Pipeline.Spool

  @doc "Returns a handle that sends each batch to `pid`, or refuses every batch with `fail` when it is set."
  @spec handle(pid(), term()) :: map()
  def handle(pid \\ self(), fail \\ nil), do: %{pid: pid, fail: fail}

  @impl true
  def write_batch(%{fail: nil, pid: pid}, batch) do
    send(pid, {:batch, batch})
    :ok
  end

  def write_batch(%{fail: reason}, _batch), do: {:error, reason}
end
