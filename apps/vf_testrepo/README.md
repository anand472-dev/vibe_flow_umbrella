# vf_testrepo

Test-only support, with no umbrella dependencies. `Vf.TestRepo` builds one git template repository on first use (on `main`, with one commit and a fixed identity), and `copy/1` makes an independent copy of it at a new path. `Vf.TestRepo.Tmp` gives each test its temporary paths. The template lives in the system temporary directory. Version 0.1.0. Status: test only.

## Public entry points

- `Vf.TestRepo.template/0`: the template's path, building the template on first use.
- `Vf.TestRepo.copy/1`: copies the template to a new path, which must not exist.
- `Vf.TestRepo.git!/2`: runs git in a directory and returns its trimmed output. It raises when git fails.
- `Vf.TestRepo.reset/0`: forgets the template, so the next call builds a new one. It is for tests of the template.
- `Vf.TestRepo.Tmp.dir/1`: a temporary path with a random name under the run's root. Nothing is created.
- `Vf.TestRepo.Tmp.root/0`: the run's root, `vf-test-<random>` in the system temporary directory. It is removed when the VM stops, whether the tests passed or failed.
- `Vf.TestRepo.Tmp.sweep/0`: removes the roots of runs whose VM is no longer alive. The first call of a run makes it, so a run that crashed is cleaned up by the next one.

## Depends on

- None.

## Used by

- Test only: `vf`, `vf_changelog`, `vf_cli`, `vf_commit`, `vf_composite`, `vf_config`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_repo`, `vf_schema`, `vf_sign` and `vf_spool`

## Tests

`cd apps/vf_testrepo && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document names this app. The testing architecture is in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 9, and the changes of 2026-12-04 at the end of that file record `vf_testrepo` as the test-only app.
