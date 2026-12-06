# vf_cli

The command modules behind `vf`, as a library. `vf doctor` checks the tools, the repository, the policy, the delivery and the forge, one line each; it changes nothing on disk and makes a network request only to probe a forge token, when one is set. `vf overview` shows the base and topic branches and the repository's branch, changes and upstream, read only. `vf release next` prints the bump and the next version from the Unreleased entries of `CHANGELOG.md`, read only. `vf shell-init` prints the shell function for bash, zsh or fish. The pipeline actions are `add`, `unstage`, `git`, `worktree`, `completion`, `debug event`, `policy list`, `policy get`, `tag` (which creates the release tags) and `tag --check`. `policy set`, `policy add` and `policy unset` write the user policy file as plain commands, outside the pipeline. The app starts no process. Version 0.1.0. Status: built.

## Public entry points

- `Vf.CLI.Doctor.main/4`: `main(args, cwd, env, opts)`, for `vf doctor`. Returns `{exit, stdout, stderr}`.
- `Vf.CLI.Overview.run/4`: `vf overview`. Read only.
- `Vf.CLI.Release.run/3`: `vf release next`. Read only. Returns `{exit, stdout, stderr}`.
- `Vf.CLI.ShellInit.run/1`: prints the shell function for `bash`, `zsh` or `fish`.
- `Vf.CLI.Commands.names/0`: the subcommand names, in the order that `vf help` lists them.
- `Vf.CLI.Policy.Write.run/3`: `policy set`, `policy add` and `policy unset`, which write the user policy file and return `{exit, stdout, stderr}`. `Vf.CLI.Policy.refuse/1` is the usage error of a bare `policy` or of a form that is not known, and `Vf.CLI.Tag.refuse/1` refuses `tag` with any argument other than none or `--check`, with exit 2. `Vf.CLI.Policy.value_text/1` formats a policy value.
- `Vf.CLI.Git.refusal/1`: the refusal of `vf git push`, or `nil` for any other argument list.
- Pipeline actions (`Vf.Pipeline.Action`: `name/0`, `needs/0`, `mutation/0`, `preflight/1`, `act/1`): `Vf.CLI.Add`, `Vf.CLI.Unstage`, `Vf.CLI.Git`, `Vf.CLI.Worktree`, `Vf.CLI.Completion` (bash, zsh and fish), `Vf.CLI.Debug.Event`, `Vf.CLI.Policy.List`, `Vf.CLI.Policy.Get`, `Vf.CLI.Tag` (its manifest reader is `Vf.CLI.Tag.Manifest`) and `Vf.CLI.Tag.Create`.

## Depends on

- `vf_interface`, `vf_config`, `vf_git`, `vf_repo`, `vf_commit`, `vf_changelog`, `vf_pipeline`
- Test only: `vf_testrepo`

## Used by

- `vf`

## Tests

`cd apps/vf_cli && mix test`. The completion and shell-init tests run zsh and fish when they are installed. Without them those tests are skipped, not passed, and CI installs both. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_cli.md](../../design/vf_cli.md) covers each command module of vf_cli: its rules, output, exit codes, state and tests, with `vf doctor` in most detail.
