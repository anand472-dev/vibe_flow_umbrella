# vf_release

`vf_release` holds the release phases of `vf` (C13). In this build it holds one of them, the publish step: `vf publish TAG` creates the forge release of TAG when none exists, then uploads the files of the repository's `dist/` directory to it, through the forge adapter of `origin`. The app starts no process. Version 0.1.0. Status: built for the publish step. Not built: the release and build recipes, the publish recipe that makes the `dist/` files, the version lookup, and the publish checkout (see Design).

## Public entry points

- `Vf.Release.Publish`: `vf publish TAG`, a `Vf.Pipeline.Action` named `publish`. It needs the repository and mutates as `publish`. `preflight/1` checks the tag argument, that `release.type` is `forge`, and that the forge of `origin` opens with its token. `act/1` lists the regular files of `dist/` in name order, finds the release of TAG, creating it with the notes `vf release TAG` when none exists, and uploads each file under its own name. A file replaces the asset of the same name.
- A `dist/` that is missing or empty exits 2 before any forge call, so nothing is created or sent. A failed upload, or a create that the forge refuses, is `publish-failed`: it exits 1 with the file (or `release TAG`) and the forge's message on standard output, and the uploads before it stay.

## Depends on

- `vf_interface`, `vf_config`, `vf_git`, `vf_pipeline`, `vf_repo`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

- `vf`: `Vf.Main` routes `vf publish` to `Vf.Release.Publish`.

## Tests

`cd apps/vf_release && mix test` (17 `test` declarations, with the fake GitHub as the forge). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`). The route tests, which check the exit codes, are in `apps/vf/test/vf/main_forge_test.exs`.

## Design

- [design/vf_interface.md](../../design/vf_interface.md), §6.3 and D-forge-target: for `release.type` forge, the publish recipe makes the files of `dist/`. vf creates the release when none exists, with the notes `vf release <tag>`, and uploads them.
- [design/vf_config.md](../../design/vf_config.md), D22: the `release.type` policy key.
- [design/vf_repo.md](../../design/vf_repo.md): D-upload-replace, a second upload of the same asset name replaces the first.

Not built:

- The release and build phases, the publish recipe (`just.publish_recipe`, which makes the `dist/` files), `Vf.Release.lookup/3` (the version lookup) and `run_phase/4`, which run the recipes through `Vf.Exec`.
- The publish checkout at `.wt/.release/<tag>`. The upload reads `dist/` of the repository root.
