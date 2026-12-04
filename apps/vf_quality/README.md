# vf_quality

The quality gate of `vf`. `vf test` runs the check recipe and then the test recipe of the repository's justfile, and prints one `PASS`, `FAIL` or `SKIP` line per step. The recipe names come from `just.check_recipe` (default `vf-check`) and `just.test_recipe` (default `vf-test`) in `vf_config`, and the recipes run through `Vf.Exec`. A check that is not in the justfile is skipped, and a failing check stops the run before the test recipe. The app starts no process. Version 0.1.0. Status: built for `vf test`.

## Public entry points

- `Vf.Quality.Test`: `vf test`. A pipeline action with no mutation, so it records no event. It exits 0 when every step passes or is skipped, 1 when a step fails, 2 on a usage error (no justfile, or `just --dump` fails), and 127 when `just` is not on the PATH.
- `Vf.Quality.Test.run/4`: runs the two steps with a given `just` binary and runner, so that a test can fake a step.
- `Vf.Quality.Recipes`: `find_just/1` finds the `just` binary on the PATH of an environment, and `discover/3` reads the recipe names of the justfile with `just --dump`, once per run.

## Depends on

- `vf_interface` (`Vf.Pipeline.Action` and `Vf.Pipeline.Cx`), `vf_config` (the `just.*` keys), `vf_git` (`Vf.Exec`)
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_commit`, `vf_composite`

## Tests

`cd apps/vf_quality && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document covers `vf_quality`. Its dependency edges and the testing rules are in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) sections 1 and 9, and the `just.*` keys are in [vf_config.md](../../design/vf_config.md) section 11.
