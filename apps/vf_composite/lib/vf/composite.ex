defmodule Vf.Composite do
  @moduledoc """
  The composite verbs of `vf` (C12): `rebase`, `update` and `sync`. Each runs a plan of steps through a
  step engine whose state lives in the git directory of the repository, so a run that a conflict stops
  (exit 3) resumes with `--continue` and is undone with `--abort`.

    * `Vf.Composite.Rebase`: `vf rebase`, the current topic onto its base.
    * `Vf.Composite.Update`: `vf update`, the current branch, a topic or `dev`, onto its base.
    * `Vf.Composite.Sync`: `vf sync`, fetches `origin`, brings `master` and `dev` up to it, and rebases the
      current topic onto its base. It never pushes, and it runs no retest: the test step needs the quality
      gates (`vf test`), which are not built.

  The engine is `Vf.Composite.Run`. Its steps are in `Vf.Composite.Plan`, its state is `Vf.Composite.State`,
  and the attestation remap of a rebase is `Vf.Composite.Remap`. The git calls go through the backend.
  """
end
