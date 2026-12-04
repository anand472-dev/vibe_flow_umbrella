# vf_quality

Status: built. Checked against `apps/vf_quality` on 2026-12-04.

## 1. Purpose

vf_quality is the quality gate of `vf`. `vf test` runs two recipes of the repository's justfile, the check recipe and then the test recipe, through `Vf.Exec`. It prints one `PASS`, `FAIL` or `SKIP` line per step and returns the exit code. The same action is the gate that `vf commit` runs (`apps/vf_commit/lib/vf/commit/action.ex`). The app owns the reading of the justfile's recipe names and the step rules. It does not own the recipe names or the other policy keys (vf_config), the recording of a run (vf_pipeline), the process runner (vf_git, `Vf.Exec`), or what the recipes check (the repository's justfile).

## 2. Public interface

| Entry point                                                                   | Kind            | Arguments and result                                                                                                                   | Exit code or error                                        |
| ----------------------------------------------------------------------------- | --------------- | -------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| `Vf.Quality.Test` (`name/0`, `needs/0`, `mutation/0`, `preflight/1`, `act/1`) | pipeline action | `preflight/1` takes a `Vf.Pipeline.Cx` whose argv is `["test"]`. `act/1` returns `{:ok, outcome, cx}` or `{:error, {tag, message}}`.   | §5                                                        |
| `Vf.Quality.Test.run/4`                                                       | function        | `(cx, root, just, runner)` runs the check and test steps with the given `just` path and runner. It returns the same shapes as `act/1`. | §5                                                        |
| `Vf.Quality.Recipes.find_just/1`                                              | function        | `(env)` returns the path of `just` on the `PATH` of `env`, or `nil`.                                                                   | `nil` when `just` is not there                            |
| `Vf.Quality.Recipes.justfile?/1`                                              | function        | `(root)` is true when `justfile`, `Justfile` or `.justfile` exists in `root`.                                                          | none                                                      |
| `Vf.Quality.Recipes.discover/3`                                               | function        | `(root, just, runner)` returns `{:ok, names}`, the recipe names from `just --dump --dump-format json`, or `{:error, message}`.         | `{:error, message}` becomes a usage error in `run/4` (§5) |

The command this app adds to `vf` is `vf test`. It takes no arguments. It prints the output of each recipe it runs, then one verdict line per step. It exits 0 when every step passes or is skipped, 1 when a step fails, 2 on a usage error, and 127 when `just` is not on the `PATH`.

## 3. Behaviour

| Rule | Statement                                                                                                                                                                                  | Enforced in                                                            | Tested in                                                                                                                                                                                                                       |
| ---- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R1   | `preflight/1` accepts exactly the argv `["test"]`. Any other argv is `{:usage, "usage: vf test"}`.                                                                                         | `apps/vf_quality/lib/vf/quality/test.ex` `preflight/1`                 | `test/vf/quality/test_test.exs`: "accepts exactly vf test, and refuses any argument with the usage"                                                                                                                             |
| R2   | The action is named `test`, needs the repository, and has a nil mutation, so a run records no event.                                                                                       | `test.ex` `name/0`, `needs/0`, `mutation/0`                            | `test_test.exs`: "is named test, needs the repository, and is read-only, so it records nothing"                                                                                                                                 |
| R3   | When `just` is not on the `PATH` of the run's environment, `act/1` returns `{:missing_tool, "just is not on PATH; install just"}`.                                                         | `test.ex` `act/1`; `recipes.ex` `find_just/1`                          | `test_test.exs`: "exits with a missing tool when just is not on the PATH of the environment"                                                                                                                                    |
| R4   | The recipe names are read once per run with `just --dump --dump-format json`, run in the repository root.                                                                                  | `test.ex` `run/4`; `recipes.ex` `discover/3`                           | `recipes_test.exs`: "runs just --dump --dump-format json in the repository"; `test_test.exs`: "NFR-C08-2: the recipes are discovered once per run"                                                                              |
| R5   | A repository with no justfile, a dump that exits non-zero, or a dump that is not a recipe map is a usage error. No recipe runs.                                                            | `recipes.ex` `discover/3`, `names/1`; `test.ex` `run/4`                | `recipes_test.exs`: "a repository with no justfile is an error, and just is not run", "an output that is not a recipe list is an error"; `test_test.exs`: "a justfile that cannot be read is a usage error, and no recipe runs" |
| R6   | The check recipe is `just.check_recipe`. If it is not in the justfile, the step prints `SKIP check: <name> is not in the justfile` and the test step still runs.                           | `test.ex` `check/2`                                                    | `test_test.exs`: "TR-8: a check recipe that is not in the justfile is skipped, and the test recipe still runs"                                                                                                                  |
| R7   | A check that fails stops the run. The test recipe does not run, and the outcome is `{:blocked, "check-failed"}`, which exits 1.                                                            | `test.ex` `gates/2`                                                    | `test_test.exs`: "TR-9: a check that fails stops the run, so the test recipe does not run"                                                                                                                                      |
| R8   | The test recipe is `just.test_recipe`. If it is not in the justfile, the step prints `FAIL test` and the outcome is `{:blocked, "no-test-recipe"}`, which exits 1. Nothing runs.           | `test.ex` `test/2`                                                     | `test_test.exs`: "a test recipe that is not in the justfile fails its step, and nothing runs"                                                                                                                                   |
| R9   | A recipe's exit code alone decides its step: 0 is `PASS`, any other code is `FAIL ... exited <code>`. A recipe that cannot start is a failed step with the reason, never an error of `vf`. | `test.ex` `run_step/4`                                                 | `test_test.exs`: "TR-4: a test recipe that exits 1 is a failed step, not an error", "a recipe that cannot run is a failed step, with the reason"                                                                                |
| R10  | Each recipe runs with `cd` to the repository root, the environment `VF_CONTEXT=test` and `VF_WORKTREE=<root>`, and a timeout of 86 400 000 ms.                                             | `test.ex` `run_step/4`, `@recipe_timeout`                              | `test_test.exs`: "runs the recipes of the justfile through Vf.Exec, with the context in their environment"                                                                                                                      |
| R11  | A recipe's output is printed before its verdict line. A newline is added to the output when it does not end in one.                                                                        | `test.ex` `line/1`                                                     | `test_test.exs`: "a recipe output that does not end in a newline gets one before its verdict"                                                                                                                                   |
| R12  | A run that passes every step returns `:pass`, which exits 0.                                                                                                                               | `test.ex` `test/2`; `apps/vf_pipeline/lib/vf/pipeline.ex` `classify/1` | `test_test.exs`: "runs the check and the test recipe, prints each step, and passes"                                                                                                                                             |

## 4. State and files

| Location                                               | Kind                             | Written by                                   | When                                                   |
| ------------------------------------------------------ | -------------------------------- | -------------------------------------------- | ------------------------------------------------------ |
| `justfile`, `Justfile` or `.justfile` in the repo root | file                             | nobody; read                                 | `Recipes.justfile?/1` and `discover/3`, once per run   |
| `just --dump --dump-format json` output                | process output, read             | `just`, run by `Vf.Exec`                     | once per run, from `Recipes.discover/3`                |
| `PATH` of the run's environment                        | environment, read                | the caller                                   | `Recipes.find_just/1` looks up `just` in it            |
| `VF_CONTEXT=test` and `VF_WORKTREE=<root>`             | environment, set for each recipe | `test.ex` `run_step/4`                       | each recipe run                                        |
| The recipes' own files and processes                   | whatever the recipe does         | the repository's recipes, not this app       | each recipe run; vf_quality cannot see what they write |
| stdout                                                 | output                           | `Vf.Pipeline.Cx.say/2`, through the pipeline | the recipe output and the verdict line of each step    |

vf_quality writes no file and no git ref of its own.

## 5. Errors

| Shape or outcome                                                                                                                                                                 | Returned by                        | Exit code | Text the user sees                                             |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- | --------- | -------------------------------------------------------------- |
| `{:usage, "usage: vf test"}`                                                                                                                                                     | `preflight/1`                      | 2         | `vf test: usage: vf test`                                      |
| `{:usage, message}`, where the message is "no justfile in the repository", "just --dump exited <n>: ...", "just --dump could not run: ...", or "just --dump gave no recipe list" | `run/4`, from `Recipes.discover/3` | 2         | `vf test: <message>`                                           |
| `{:missing_tool, "just is not on PATH; install just"}`                                                                                                                           | `act/1`                            | 127       | `vf test: just is not on PATH; install just`                   |
| `{:blocked, "check-failed"}`                                                                                                                                                     | `gates/2`                          | 1         | `SKIP test: the check failed, so the test recipe does not run` |
| `{:blocked, "test-failed"}`                                                                                                                                                      | `test/2`                           | 1         | `FAIL test: <name> exited <code>`                              |
| `{:blocked, "no-test-recipe"}`                                                                                                                                                   | `test/2`                           | 1         | `FAIL test: <name> is not in the justfile`                     |
| `:pass`                                                                                                                                                                          | `test/2`                           | 0         | `PASS test: <name>`                                            |

The exit codes come from `apps/vf_pipeline/lib/vf/pipeline.ex`: a `missing_tool` error is 127, every other error tag is 2, and a blocked outcome is 1. A step that cannot run is `FAIL <label>: <name> could not run: <reason>`, and its run is blocked like any other failed step.

## 6. Dependencies

- **Depends on:** `vf_interface` (`Vf.Pipeline.Action` and `Vf.Pipeline.Cx`, in `apps/vf_interface/lib/vf/pipeline/`); `vf_config` (`Vf.Config.value/2`, for `just.check_recipe` and `just.test_recipe`); `vf_git` (`Vf.Exec.run/3`, the runner for every recipe).
- **Test only:** `vf_testrepo` (`Vf.TestRepo.Tmp`, for scratch directories in `test_test.exs`).
- **Used by:** `vf` (`apps/vf/lib/vf/main.ex` runs `Vf.Quality.Test` for `vf test`); `vf_commit` (`apps/vf_commit/lib/vf/commit/action.ex` aliases `Vf.Quality.Test` as the gate of `vf commit`); `vf_composite` (`apps/vf_composite/lib/vf/composite/retest.ex` aliases `Vf.Quality.Recipes` and `Vf.Quality.Test`).

Both lists match the `mix.exs` files. Every runtime dependency in `apps/vf_quality/mix.exs` is named in `lib/`.

## 7. Decisions

- [ADR-E11](DECISIONS.md): `test` is in the first milestone's command list, so `vf test` is built in this build.
- [ADR-E09](DECISIONS.md): the quality gate is `just vf-check` and `just vf-test`. This app runs those two recipes by name and reads their exit codes; the tools they run are the decision's.
- [ADR-E16](DECISIONS.md): the app starts no process. `test/test_helper.exs` starts `Vf.Exec.Supervisor` for the tests, and `Vf.Exec` runs every recipe under it.

## 8. Tests

- Run: `cd apps/vf_quality && MIX_ENV=test mix coveralls` (the gate is 100%; `coveralls.json` skips `test/support/`).
- `test/vf/quality/recipes_test.exs`: `find_just/1`, `justfile?/1` and `discover/3`, with a fake runner.
- `test/vf/quality/test_test.exs`: the action (`name/0`, `preflight/1`, `act/1`) and `run/4`, with the check and test recipes faked through `Vf.Quality.FakeJust`.
- `test/support/fake_just.ex` (`Vf.Quality.FakeJust`): writes a `just` shell script whose `--dump` prints the recipe names it was given, and whose recipes print `VF_CONTEXT` and exit with the code given for them.
- `test/test_helper.exs`: starts `Vf.Exec.Supervisor` (ADR-E16).
- Not covered: a real `just` binary (every test uses `FakeJust` or a fake runner); the one-day recipe timeout, which no test reaches; the exit codes of `vf test` as the `vf` binary reports them, which come from the pipeline's mapping in `apps/vf_pipeline/lib/vf/pipeline.ex` and are not tested in this app.

## 9. Not built and known gaps

- `Vf.Exec` does not read the interrupt flag of `Vf.Interrupt` (`apps/vf/lib/vf/interrupt.ex`), and `apps/vf_git/lib/vf/exec.ex` has no reference to it. An interrupt therefore does not end a running recipe. The design says a child is killed when `Vf.Interrupt` fires ([ARCHITECTURE.md](ARCHITECTURE.md), the `Vf.Exec` entry), and [ADR-E17](DECISIONS.md) records the same gap (amended 2026-12-04).
- A recipe has no timeout shorter than one day (`@recipe_timeout` in `test.ex`), so a hung recipe holds the gate until it exits. Other callers of `Vf.Exec` get its 30-second default.
- `Vf.Exec.run/3` returns a recipe's output whole, after the process exits, so a long recipe shows no output until it ends.
