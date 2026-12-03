defmodule Vf.Pipeline.Emit do
  @moduledoc """
  Adds an event that an action produced to the context of its run (`Vf.Pipeline.Cx`).

  The pipeline writes an emitted event after the trace and before the `command` event, in the batch
  of the run (I1). An action emits only the kinds it owns: `debug`, `commit`, `flow`, `gate`,
  `test_run` and `reconcile`. The `trace`, `command` and `waka` events are the pipeline's own.
  """

  alias Vf.Pipeline.Cx
  alias Vf.Schema.Kinds

  @payloads %{
    commit: Kinds.Commit,
    gate: Kinds.Gate,
    reconcile: Kinds.Reconcile,
    test_run: Kinds.TestRun
  }

  @doc """
  Adds a `kind` event whose fields are `data`, and returns the context. `:debug` takes the object as
  given. Any other kind must be one of the kinds an action emits, or the call raises.
  """
  @spec emit(Cx.t(), atom(), map()) :: Cx.t()
  def emit(cx, :debug, data), do: add(cx, :debug, %Kinds.Debug{fields: data})

  def emit(cx, kind, data) when is_map_key(@payloads, kind) do
    add(cx, kind, struct(Map.fetch!(@payloads, kind), data))
  end

  def emit(_cx, kind, _data) do
    raise ArgumentError, "an action does not emit a #{inspect(kind)} event"
  end

  @doc """
  Adds a `flow` event for the git-flow operation `op` and the refs it changed. Each change is a map
  of `:name`, `:old` and `:new`. The run fills the command, the exit code and the result when it
  writes the event.
  """
  @spec emit_flow(Cx.t(), atom(), [map()]) :: Cx.t()
  def emit_flow(cx, op, refs) do
    add(cx, :flow, %Kinds.Flow{op: op, refs_changed: Enum.map(refs, &struct(Kinds.RefMove, &1))})
  end

  defp add(cx, kind, payload) do
    %{cx | emitted: cx.emitted ++ [%{kind: kind, payload: payload}]}
  end
end
