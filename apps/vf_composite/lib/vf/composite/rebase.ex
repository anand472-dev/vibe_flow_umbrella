defmodule Vf.Composite.Rebase do
  @moduledoc """
  `vf rebase [--continue | --abort]` (C12). It rebases the current topic branch onto its base, the branch
  it started from, and runs the attestation remap. A conflict stops it with exit 3. `--continue` goes on
  after the conflict is resolved, and `--abort` puts the branch back. Only a topic branch is rebased.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Composite.{Plan, Run}
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "rebase"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :rebase

  @impl true
  def preflight(%Cx{} = cx), do: Run.preflight(cx, &Plan.rebase/2)

  @impl true
  def act(%Cx{} = cx), do: Run.act(cx, &Plan.rebase/2)
end
