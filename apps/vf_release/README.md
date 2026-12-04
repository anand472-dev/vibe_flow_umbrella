# vf_release

The release phases of `vf`. In this build it holds one of them, the publish step: `vf publish TAG` creates the forge release of TAG when none exists, then uploads the files of the repository's `dist/` directory to it, through the forge adapter of `origin`. The app starts no process. Version 0.1.0. Status: built for the publish step. Not built: the release and build phases, the publish recipe that makes the `dist/` files, the version lookup, and the publish checkout.

## Public entry points

- `Vf.Release.Publish`: `vf publish TAG`, a pipeline action named `publish`. `preflight/1` checks the tag argument, that `release.type` is `forge`, and that the forge of `origin` opens with its token (`VF_FORGE_TOKEN` by default). `act/1` lists the regular files of `dist/` in name order, finds the release of TAG (creating it with the notes `vf release TAG` when none exists), and uploads each file under its own name. A file replaces the asset of the same name.
- A `dist/` that is missing or empty exits 2 before any forge request. A failed upload, or a create that the forge refuses, is `publish-failed`: the run exits 1, prints the file (or `release TAG`) and the forge's message on standard output, and the uploads before it stay.

## Depends on

- `vf_interface`, `vf_config`, `vf_git`, `vf_pipeline`, `vf_repo`
- Test only: `vf_testrepo`, `vf_test_mock`

## Used by

- `vf`

## Tests

`cd apps/vf_release && mix test`. The tests use `Vf.TestMock.FakeGitHub` as the forge. The route tests that check the exit codes are in `apps/vf/test/vf/main_forge_test.exs`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

- [vf_interface.md](../../design/vf_interface.md), section 6.3 and D-forge-target: for `release.type` `forge`, the publish recipe makes the `dist/` files, and vf creates the release and uploads them.
- [vf_config.md](../../design/vf_config.md), D22: the `release.type` key.
- [vf_repo.md](../../design/vf_repo.md), D-upload-replace: a second upload of the same asset name replaces the first.
