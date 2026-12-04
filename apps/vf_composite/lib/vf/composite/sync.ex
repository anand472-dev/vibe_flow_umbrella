defmodule Vf.Composite.Sync do
  @moduledoc """
  `vf sync [--continue | --abort]` (C12). From a topic or a base branch (`master` or `dev`) it fetches
  `origin`, and brings the checked-out branch up to `origin`'s copy when origin is ahead, by a fast-forward
  merge in its worktree. It then fast-forwards `master` and `dev` to the remote's branches, and `dev` to
  `master` when `branches.linear` is set. A branch that has diverged from its remote is refused, since only
  a fast-forward moves a branch. From a topic it then rebases onto its base; from a base it stops there.
  It never pushes.

  The retest runs after the rebase and before the attestation remap, in the worktree of the topic. It is
  the check and test recipes of `vf test` (`Vf.Composite.Retest`). A failing step stops the sync with
  exit 3, `--continue` runs the retest again, and `--abort` undoes the rebase and the base moves, and it is refused when the branch has moved since the stop. A
  repository with no justfile skips the retest with a SKIP line, and a `just` that is not on the PATH
  stops the sync.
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
