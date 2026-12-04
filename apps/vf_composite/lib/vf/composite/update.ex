defmodule Vf.Composite.Update do
  @moduledoc """
  `vf update [--continue | --abort]` (C12). It updates the current branch from its base: a topic is
  rebased onto the base it started from, and `dev` is rebased onto `master`, its parent. A topic with no
  commits of its own moves forward by fast-forward, so no merge commit is made. `master` has no base and
  is refused. A conflict stops it with exit 3, and `--continue` and `--abort` resume or undo it.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Composite.{Plan, Run}
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "update"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :update

  @impl true
  def preflight(%Cx{} = cx), do: Run.preflight(cx, &Plan.update/2)

  @impl true
  def act(%Cx{} = cx), do: Run.act(cx, &Plan.update/2)
end
