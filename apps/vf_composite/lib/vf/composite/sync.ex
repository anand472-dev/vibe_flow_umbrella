defmodule Vf.Composite.Sync do
  @moduledoc """
  `vf sync [--continue | --abort]` (C12). From a topic branch it fetches `origin`, fast-forwards `master`
  and `dev` to the remote's branches, fast-forwards `dev` to `master` when `branches.linear` is set, and
  rebases the topic onto its base. A branch that has diverged from its remote is refused, since only a
  fast-forward moves a base. It never pushes.

  The retest that C12 names after the rebases is absent. It needs the quality gates (`vf test`), which
  are not built. The step would sit in `Vf.Composite.Plan.sync/2`, after the rebase step and before the
  remap, and it would be a step of its own in `Vf.Composite.State`.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Composite.{Plan, Run}
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "sync"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :sync

  @impl true
  def preflight(%Cx{} = cx), do: Run.preflight(cx, &Plan.sync/2)

  @impl true
  def act(%Cx{} = cx), do: Run.act(cx, &Plan.sync/2)
end
