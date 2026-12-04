# vf_flow

The branch model and the git-flow verbs of `vf`: `init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote` and `integrate`. Each verb is a `Vf.Pipeline.Action`. Git is read and written through `Vf.Git.Backend`, the policy comes from `vf_config`, and `log` reads each commit's attestation through `Vf.Ledger.read/2`. `integrate` asks the forge for the review request of the checked-out topic. It needs a passing attestation for HEAD and the GitHub adapter; once the request is approved, it fast-forwards the topic into its target and pushes the target. The changelog step is not built. The app starts no process. Version 0.1.0. Status: built.

## Public entry points

Each verb implements `name/0`, `needs/0`, `mutation/0`, `preflight/1` and `act/1`:

- `Vf.Flow.Init`: `vf init`. Writes the branch model to the `gitflow.*` keys and creates `master` and `dev` where they are missing.
- `Vf.Flow.Clone`: `vf clone URL DIR`. Clones through the backend that the policy selects for `clone`, checks out `dev` when the remote has it, then runs `init`.
- `Vf.Flow.Start`: `vf start`. Creates a topic branch and its worktree at `.wt/<branch>`.
- `Vf.Flow.Log`: `vf log`. Lists the topic's commits that its base does not have, each marked with its attestation.
- `Vf.Flow.Delete`: `vf delete`. Removes a topic branch, its worktree and its keys. An unmerged topic is refused unless it is forced.
- `Vf.Flow.Rename`: `vf rename`. Moves a topic branch, its worktree and its keys to a new name of the same type.
- `Vf.Flow.Promote`: `vf promote`. Fast-forwards the parent of the base branch (`gitflow.branch.<base>.parent`) to the base branch.
- `Vf.Flow.Integrate`: `vf integrate`. Checks the review request and its approval, then runs the local steps in `Vf.Flow.Integrate.Local`. The forge never merges.
- `Vf.Flow.Status`: `vf status`. Read only.

## Depends on

- `vf_interface`, `vf_git`, `vf_pipeline`, `vf_ledger`, `vf_schema`, `vf_config`, `vf_repo`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

- `vf`, `vf_composite`

## Tests

`cd apps/vf_flow && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document covers `vf_flow`. The branch-flow keys that its verbs read are in [vf_config.md](../../design/vf_config.md) section 11.3, and the steps of `integrate` are in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 6.
