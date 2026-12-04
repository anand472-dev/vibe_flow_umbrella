# vf

The entry app: the `vf` escript and `Vf.Main`, which parses the command line, routes each command to the app that owns it and prints the result. `Vf.Application` starts the supervision tree of one run, `Vf.Run.Supervisor`, which holds `Vf.Interrupt`, `Vf.Telemetry.Collector` and `Vf.Exec.Supervisor`. Version 0.5.0. Status: built. Every command that `vf help` lists is run or refused with exit 2.

## Public entry points

- `Vf.Main.main/1`: the escript entry point. It runs `run/3` with the working directory and the environment, prints the output and halts with the exit code. It is the only function that halts the VM.
- `Vf.Main.run/3`: `run(argv, cwd, env)`, the seam that the tests call. It returns `{exit, stdout, stderr}`, or only the exit code for a pipeline command, which prints its own output.
- `Vf.Main.run_pipeline/4` and `Vf.Main.run_action/3`: `run_pipeline` opens the writable spool (exit 75 when it cannot be opened) and runs a `Vf.Pipeline.Action`. `run_action` runs one with the real interrupt count.
- `Vf.Help.usage/1`: `usage(name)` returns `{:ok, text}` with a command's help, or `:error`.
- `Vf.Interrupt`: `interrupt/1`, `interrupted?/1` and `count/1`. The first interrupt sets a flag; the second runs the cleanups and halts with status 130.
- `Vf.Telemetry.Collector`: `record/3` and `events/1`. It keeps a run's events in arrival order and exports nothing.

Routing in `Vf.Main.run/3`:

- Answered by `vf` itself: `help`, `--help`, `-h`, `version`, and `-h` after a command name, which prints that command's help.
- Refused with exit 2: `push` and `finish` ("not available yet"); `policy set`, `policy add` and `policy unset`, through `Vf.CLI.Policy`; `tag` with anything other than `--check`, through `Vf.CLI.Tag.refuse/1`; and `git push`, through `Vf.CLI.Git.refusal/1`.
- Anything else: exit 2, "unknown command", with the usage text.

The escript is configured in `apps/vf/mix.exs` (`main_module: Vf.Main`, `name: "vf"`). `scripts/build_vf.sh` builds it.

## Depends on

- `vf_cli`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_schema`, `vf_spool`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

- None.

## Tests

`cd apps/vf && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`). The tests of each route are in `test/vf/`, for example `main_forge_test.exs`.

## Design

[ARCHITECTURE.md](../../design/ARCHITECTURE.md): section 4 (the supervision tree) and section 5 (the exit path). The changes of 2026-12-03 make this app the owner of `Vf.Application`.
