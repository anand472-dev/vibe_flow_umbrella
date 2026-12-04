# vf_git

Git access for the umbrella. `Vf.Git.Wrapper` implements the `Vf.Git.Backend` behaviour (defined in `vf_interface`) on top of the vendored `git_wrapper_ex` v0.7.0 in `vendor/git_wrapper_ex`. A callback that cannot run returns an error and never falls back to another backend. Every git process runs through `Vf.Exec`. `Vf.Git.CLI` is a stub that refuses every call. The app starts no process of its own. Version 0.2.0. Status: built for the wrapper backend; the `cli` backend is a stub.

## Public entry points

- `Vf.Git.impl/1`: the backend module for `:wrapper` or `:cli`.
- `Vf.Git.Wrapper`: the working `Vf.Git.Backend` implementation. Callers pass it as the backend module.
- `Vf.Git.CLI`: the `cli` stub. Every callback returns `{:error, {:not_available, message}}`.
- `Vf.Exec.run/3`: runs a binary in a task of `Vf.Exec.Supervisor`, with a cleared environment. It kills the process on timeout and returns `{:error, reason}` instead of raising.
- `Vf.Git.Runner`: the runner that the vendored library calls, so its git processes go through `Vf.Exec`.
- `Vf.Git.Errors.from_git/1`: maps an error term to a `Vf.Git.Error`.
- `Vf.Git.GitDirs.read/1`: the git directory and the common directory of a checkout.
- `Vf.Git.Raw.run/2`: runs git for the callbacks that the vendored library has no function for.
- `Vf.Git.Parse`: pure readers of git's ref, reflog and numstat output.

## Depends on

- `vf_interface`
- The vendored `git_wrapper_ex`, a path dependency in `vendor/` and not an umbrella app
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_cli`, `vf_commit`, `vf_composite`, `vf_config`, `vf_flow`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_repo`
- Test only: `vf_ledger`, `vf_sign`

## Tests

`cd apps/vf_git && mix test`, which includes `test/conformance`. Its test helper starts `Vf.Exec.Supervisor`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_git.md](../../design/vf_git.md) is the design of the git behaviour. The vendoring is recorded in [DECISIONS.md](../../design/DECISIONS.md) as ADR-E17. The `git.backend` key, which picks `wrapper` or `cli`, is in [vf_config.md](../../design/vf_config.md) section 12.
