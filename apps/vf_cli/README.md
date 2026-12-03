# vf_cli

The command-line commands of `vf`, as a library. It holds `doctor` (checks the tools, the repository, the policy, the delivery and the forge), `overview` (the base and topic branches, then the repository's branch, changes and upstream; read only), `shell-init` (a shell function that moves the shell into the worktree a command reports), and the pipeline actions `add`, `unstage`, `git`, `worktree`, `completion`, `debug event`, `policy list`, `policy get` and `tag --check`. The entry app `vf` routes to them. The app starts no process. Version 0.1.0. Status: built.

## Public entry points

- `Vf.CLI.Doctor.main/4`: `main(args, cwd, env, opts)` for `vf doctor`. Returns `{exit, stdout, stderr}`. It changes nothing on disk and makes a network request only with `--probe`.
- `Vf.CLI.Overview.run/4`: `vf overview`. Read only.
- `Vf.CLI.ShellInit.run/1`: prints the shell function for `bash`, `zsh` or `fish`.
- `Vf.CLI.Commands.names/0`: the subcommand names, in the order `vf help` lists them.
- `Vf.CLI.Policy.refuse/1`: refuses `policy set`, `add` and `unset` as not built yet. `value_text/1` formats a policy value.
- `Vf.CLI.Tag.refuse/1`: refuses `vf tag` with anything other than `--check` as not built yet.
- Pipeline actions (`Vf.Pipeline.Action`: `name/0`, `needs/0`, `mutation/0`, `preflight/1`, `act/1`):
  - `Vf.CLI.Add`, `Vf.CLI.Unstage`, `Vf.CLI.Git`, `Vf.CLI.Worktree`
  - `Vf.CLI.Completion` (`bash`, `zsh`, `fish`), `Vf.CLI.Debug.Event`
  - `Vf.CLI.Policy.List`, `Vf.CLI.Policy.Get`
  - `Vf.CLI.Tag` (`--check`, with the manifest reader `Vf.CLI.Tag.Manifest`)

## Depends on

- `vf_interface`, `vf_config`, `vf_git`, `vf_repo`, `vf_commit`, `vf_pipeline`
- Test only: `vf_testrepo`

## Used by

- `vf`

## Tests

`cd apps/vf_cli && mix test` (130 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[design/vf_cli.md](../../design/vf_cli.md). It covers `vf doctor` only.
