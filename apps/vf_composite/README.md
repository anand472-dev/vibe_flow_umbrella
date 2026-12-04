# vf_composite

The composite verbs of `vf`: `rebase`, `update` and `sync`. Each is a `Vf.Pipeline.Action` that runs a plan of steps through a resumable step engine. A conflict stops a run with exit 3. `--continue` resumes it at the step that stopped, and `--abort` undoes it. Version 0.1.0.

## Public entry points

- `Vf.Composite.Rebase`: `vf rebase`. Rebases the current topic onto its base.
- `Vf.Composite.Update`: `vf update`. Rebases the current topic, or `dev` onto `master`, onto its base. A topic with no commits of its own fast-forwards.
- `Vf.Composite.Sync`: `vf sync`. Fetches `origin`, fast-forwards `master` and `dev` to the remote, fast-forwards `dev` to `master` when `branches.linear` is set, then rebases the topic. It never pushes, and it has no retest step.

## State

The state of a run that is in progress is `vf-composite.json` in the common git directory of the repository (`Vf.Composite.State`). It is per repository, so every worktree sees the same run. The file is removed when a run finishes or is aborted. A file that does not decode is a refusal, not a crash.

## Depends on

- `vf_interface`, `vf_pipeline`, `vf_flow`, `vf_ledger`, `vf_schema`, `vf_config`
- `vf_git` (the backend, which the tests use)
- Test only: `vf_testrepo`

## Used by

- `vf`

## Tests

`cd apps/vf_composite && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).
