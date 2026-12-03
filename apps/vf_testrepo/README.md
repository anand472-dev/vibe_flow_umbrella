# vf_testrepo

`vf_testrepo` is test-only support, and it has no umbrella dependencies. It also gives each test its temporary paths (`Vf.TestRepo.Tmp`). `Vf.TestRepo` builds one git template repository on first use (on `main`, with one commit and a fixed identity). `copy/1` makes an independent copy of it at a new path. The template lives in the system temporary directory, and this module does not remove it. Status: test-only.

## Public entry points

- `Vf.TestRepo.template/0`: returns the template's path, building the template on first use.
- `Vf.TestRepo.copy/1`: copies the template to a new path. The path must not exist.
- `Vf.TestRepo.git!/2`: runs git in a directory and returns its trimmed output. It raises when git fails.
- `Vf.TestRepo.reset/0`: forgets the template, so the next call builds a new one. It is for tests of the build.
- `Vf.TestRepo.Tmp.dir/1`: a temporary path for a test, with a random name under the run's root. Nothing is created.
- `Vf.TestRepo.Tmp.root/0`: the run's root, `vf-test-<random>` in the system temporary directory. It is removed when the VM stops, whether the tests passed or failed.
- `Vf.TestRepo.Tmp.sweep/0`: removes the roots of VMs that are no longer alive. The first call of a run makes it, so a crashed run is cleaned up by the next one.

## Depends on

None.

## Used by

Test only: `vf`, `vf_changelog`, `vf_cli`, `vf_config`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_repo`, `vf_schema`, `vf_sign` and `vf_spool` declare it as a test-only dependency.

## Tests

Run `mix test` in `apps/vf_testrepo`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No design document names this app. The nearest is [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md), §9, the testing architecture. That section describes a test-only app named `vf_testsupport`, not `vf_testrepo`.
