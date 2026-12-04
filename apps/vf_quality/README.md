# vf_quality

The quality gates of `vf` (C08). `vf test` runs the `check` recipe, then the `test` recipe, from the repository's justfile, and prints one `PASS`, `FAIL` or `SKIP` line per step. The recipe names come from `vf_config`, and the recipes run through `Vf.Exec`. The app starts no process. Version 0.1.0. Status: built for `vf test`. Not built: a test fingerprint, and the build, release and publish recipes (see Design).

## Public entry points

- `Vf.Quality.Test`: `vf test`. A pipeline action with no mutation, so it records no event. It exits 0 when every step passes or is skipped, 1 when a step fails, 2 on a usage error (no justfile, or `just --dump` fails), and 127 when `just` is not on the PATH.
- `Vf.Quality.Test.run/4`: runs the two steps with a given `just` binary and runner, so a test can fake a step.
- `Vf.Quality.Recipes`: `find_just/1` (the `just` binary on the PATH of an environment) and `discover/3` (the recipe names of the justfile, read with `just --dump --dump-format json`, once per run).

The recipe names are `just.check_recipe` (default `vf-check`) and `just.test_recipe` (default `vf-test`). A check that is not in the justfile is skipped. A failing check stops the run before the test recipe. A test recipe that is not in the justfile is a failed step.

## Depends on

- `vf_interface` (`Vf.Pipeline.Action` and `Vf.Pipeline.Cx`), `vf_config` (the `just.*` keys), `vf_git` (`Vf.Exec`)
- Test only: `vf_testrepo`

## Used by

- `vf`: routes `vf test` to `Vf.Quality.Test`.

## Tests

`cd apps/vf_quality && mix test` (22 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

- [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md): the dependency edges (§1) and the testing rules (§9).
- No design document is named for `vf_quality`. The C08 spec that the moduledocs cite is not in `design/`.

Not built, or differing from the design:

- Test fingerprint: `design/DECISIONS.md` says the Rust build fingerprints tests (C08), and `design/vf_config.md` describes `test.env_fingerprint` as the names "included in the test fingerprint". No code here computes a test fingerprint, and no code outside `vf_config` reads that key.
- Build, release and publish: `vf test` runs only the check and test recipes. `just.build_recipe`, `just.release_recipe` and `just.publish_recipe` are `vf_config` keys, and their owner, `vf_release`, is not built.
- `vf_schema`: ARCHITECTURE §1 gives `vf_quality` a `vf_schema` edge. `mix.exs` does not list it.
- `vf_reconcile`: ARCHITECTURE §1 gives `vf_quality` an edge to `vf_reconcile` (the `Finding` type, C09). No `vf_reconcile` app is built.
- ARCHITECTURE's "Changes checked against the apps (2026-12-04)" lists `vf_quality` as not built. It is built in this tree.
