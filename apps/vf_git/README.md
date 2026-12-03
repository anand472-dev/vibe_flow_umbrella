# vf_git

Git access for the umbrella. `Vf.Git.Wrapper` implements the `Vf.Git.Backend` behaviour (defined in `vf_interface`) on top of the vendored `git_wrapper_ex` v0.7.0, pinned in `vendor/git_wrapper_ex`. A callback that cannot run returns an error and never falls back to another backend. Every git process runs through `Vf.Exec`. `Vf.Git.CLI` is a stub that refuses every call. The app starts no process of its own. Version 0.2.0. Status: built for the wrapper backend; the `cli` backend is a stub.

## Public entry points

- `Vf.Git.impl/1`: the backend module for `:wrapper` or `:cli`.
- `Vf.Git.Wrapper`: the working `Vf.Git.Backend` implementation. Callers pass it as the backend module.
- `Vf.Git.CLI`: the `cli` stub. Every callback returns `{:error, {:not_available, message}}`.
- `Vf.Exec.run/3`: runs a binary in a task of `Vf.Exec.Supervisor` with a cleared environment, kills it on timeout, and returns `{:error, reason}` instead of raising.
- `Vf.Git.Errors.from_git/1`: maps an error term to a `Vf.Git.Error`.
- `Vf.Git.GitDirs.read/1`: the git directory and the common directory of a checkout, from one `rev-parse`.
- `Vf.Git.Raw.run/2`: runs git for the callbacks that the vendored library has no function for.
- `Vf.Git.Parse`: pure readers of git's ref, reflog and numstat output.

## Depends on

- `vf_interface`
- The vendored `git_wrapper_ex` (a path dependency in `vendor/`, not an umbrella app)

## Used by

- `vf_cli`, `vf_config`, `vf_flow`, `vf_pipeline`, `vf_repo`
- Test only: `vf_ledger`, `vf_sign`

## Tests

`cd apps/vf_git && mix test` (115 `test` declarations, including `test/conformance`). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[design/specs/vf_interface/C15-vf_git.md](../../design/specs/vf_interface/C15-vf_git.md), the git behaviour spec. The vendoring is recorded in ADR-E17 of [design/DECISIONS.md](../../design/DECISIONS.md).
