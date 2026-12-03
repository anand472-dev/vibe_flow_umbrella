defmodule Vf.Application do
  @moduledoc """
  The supervision tree of one `vf` invocation (design/ARCHITECTURE.md §4, ADR-E16).

  `Vf.Run.Supervisor` is the root. Its one child is `Vf.Exec.Supervisor`, the `Task.Supervisor`
  that `Vf.Exec` runs every operating-system process under. The strategy is `:one_for_one` with
  `max_restarts: 0`: a crash inside a run is a failed run, and it is never restarted.
  """

  use Application

  @impl true
  @doc "Starts `Vf.Run.Supervisor`, with `Vf.Exec.Supervisor` as its only child."
  def start(_type, _args) do
    children = [{Task.Supervisor, name: Vf.Exec.Supervisor}]

    Supervisor.start_link(children,
      strategy: :one_for_one,
      max_restarts: 0,
      name: Vf.Run.Supervisor
    )
  end
end
