# vf_composite

The composite verbs of `vf`: `rebase`, `update` and `sync`. Each is a `Vf.Pipeline.Action` that runs a plan of steps through a resumable step engine. A conflict stops the run with exit 3; `--continue` resumes it at the step that stopped, and `--abort` undoes it. The state of a run in progress is `vf-composite.json` in the repository's common git directory, so every worktree sees the same run, and the file is removed when the run finishes or is aborted. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Composite.Rebase`: `vf rebase`, which rebases the current topic onto its base.
- `Vf.Composite.Update`: `vf update`, which rebases the current branch, a topic or `dev`, onto its base. A topic with no commits of its own moves forward by fast-forward.
- `Vf.Composite.Sync`: `vf sync`, from a topic or a base (`master` or `dev`). It fetches `origin`, fast-forwards the checked-out branch to `origin`'s copy when origin is ahead, and fast-forwards `master` and `dev` to their remote copies. With `branches.linear` set, it fast-forwards `dev` to `master`. A topic is then rebased and retested with the `vf test` steps (`Vf.Composite.Retest`), and a failing retest stops the run with exit 3. It never pushes.
- `Vf.Composite.State`: reads, writes and deletes the state file of a run.

## Depends on

- `vf_interface`, `vf_pipeline`, `vf_flow`, `vf_ledger`, `vf_schema`, `vf_config`, `vf_git`, `vf_quality`
- Test only: `vf_testrepo`

## Used by

- `vf`

## Tests

`cd apps/vf_composite && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document covers `vf_composite`. Its dependency edges are in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 1, and [vf_pipeline.md](../../design/vf_pipeline.md) lists it among the commands that run the pipeline.
