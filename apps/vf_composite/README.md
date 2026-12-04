# vf_composite

The composite verbs of `vf`: `rebase`, `update` and `sync`. Each is a `Vf.Pipeline.Action` that runs a plan of steps through a resumable step engine. A conflict stops a run with exit 3. `--continue` resumes it at the step that stopped, and `--abort` undoes it. Version 0.1.0.

## Public entry points

- `Vf.Composite.Rebase`: `vf rebase`. Rebases the current topic onto its base.
- `Vf.Composite.Update`: `vf update`. Rebases the current topic, or `dev` onto `master`, onto its base. A topic with no commits of its own fast-forwards.
- `Vf.Composite.Sync`: `vf sync`, from a topic or a base (`master` or `dev`). Fetches `origin`, brings the checked-out branch up to `origin`'s copy when origin is ahead (fast-forward only, in its worktree), fast-forwards `master` and `dev` to the remote, and fast-forwards `dev` to `master` when `branches.linear` is set. A topic is then rebased and retested with the `vf test` steps (`Vf.Composite.Retest`, after the rebase and before the remap); a base stops there. A failing retest stops the run with exit 3; a repository with no justfile skips it. It never pushes.

## State

The state of a run that is in progress is `vf-composite.json` in the common git directory of the repository (`Vf.Composite.State`). It is per repository, so every worktree sees the same run. The file is removed when a run finishes or is aborted. A file that does not decode is a refusal, not a crash.

## Depends on

- `vf_interface`, `vf_pipeline`, `vf_flow`, `vf_ledger`, `vf_schema`, `vf_config`
- `vf_git` (the backend, which the tests use), `vf_quality` (the retest of `sync`)
- Test only: `vf_testrepo`

## Used by

- `vf`

## Tests

`cd apps/vf_composite && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).
