# vf

The entry app and the `vf` command. `Vf.Main` parses the command line and routes each command to the app that owns it. `Vf.Application` is the supervision tree of one invocation: `Vf.Run.Supervisor` (`one_for_one`, `max_restarts: 0`) runs `Vf.Interrupt`, `Vf.Telemetry.Collector` and `Vf.Exec.Supervisor`. Version 0.1.0. Status: built, as the escript entry point. Most commands that are not built are routed to a stub or a refusal (see below).

## Public entry points

- `Vf.Main.main/1`: the escript entry point. It starts `:vf`, runs `run/3` with the working directory and the environment, prints the output and halts with the exit code. It is the only function that halts the VM.
- `Vf.Main.run/3`: `run(argv, cwd, env)`, the seam the tests call. It returns `{exit, stdout, stderr}`, or only the exit code for pipeline commands.
- `Vf.Help.usage/1`: `usage(name)` returns `{:ok, text}` with the help of a command, which `-h` and `--help` print after its name, or `:error`.
- `Vf.Main.run_pipeline/4`: opens the writable spool (exit 75 when it cannot be opened) and runs a `Vf.Pipeline.Action`. `run_action/3` runs one with the real interrupt count.
- `Vf.Interrupt`: `interrupt/1`, `interrupted?/1`, `count/1`. The first interrupt sets a flag; the second halts with status 130.
- `Vf.Telemetry.Collector`: `record/3` and `events/1`. It keeps a run's events and exports nothing.

Routes in `Vf.Main.run/3`:

- Built, not pipeline actions: `doctor` (`Vf.CLI.Doctor`), `overview` (`Vf.CLI.Overview`), `shell-init` (`Vf.CLI.ShellInit`), `help`, `--help`, `-h`, `version`.
- Pipeline actions: `init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote` (`Vf.Flow.*`); `add`, `unstage`, `worktree`, `completion`, `debug event`, `policy list`, `policy get`, `tag --check` (`Vf.CLI.*`), and `git`, which `Vf.CLI.Git` always runs through the wrapper backend, so `vf git` runs git and refuses `push`.
- Pipeline actions of the other apps: `commit` (`Vf.Commit.Action`), `test` (`Vf.Quality.Test`), `sync`, `rebase`, `update` (`Vf.Composite.*`), `integrate` (`Vf.Flow.Integrate`), `publish` (`Vf.Release.Publish`), `flush` (`Vf.Delivery.Flush`). None of them is a stub.
- `policy set`, `policy add`, `policy unset`: refused as not built yet. `tag` with anything other than `--check`: refused as not built yet (`Vf.CLI.Tag.refuse/1`).
- Refused (exit 2, "not available yet"): `push`, `finish`.
- Anything else: exit 2, "unknown command", with the usage text.

Escript (`apps/vf/mix.exs`): `escript: [main_module: Vf.Main, name: "vf"]`. `scripts/build_vf.sh` runs `mix escript.build` in this app and prints the path of the binary.

## Depends on

- `vf_cli`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_schema`, `vf_spool`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

None.

## Tests

`cd apps/vf && mix test` (62 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/` and `lib/vf/application.ex`).

## Design

[design/ARCHITECTURE.md](../../design/ARCHITECTURE.md): §1, §4 and the changes of 2026-12-03. No `design/vf.md` exists.
