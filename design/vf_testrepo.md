# vf_testrepo

Status: built, as test support only. Checked against `apps/vf_testrepo` on 2026-12-04.

## 1. Purpose

`vf_testrepo` is test support. It is never in a release, it has no umbrella dependency, and 17 apps list it with `only: :test`. It builds one git template repository per VM, on first use, and gives each test an independent copy of it, so tests do not run `git init` and a commit each time. It also gives each test run one temporary root, under the system temporary directory, from which tests take their paths; the root is removed when the VM stops, and the roots of dead runs are swept. It owns the template and the lifecycle of the temporary root. It does not own the fixtures of any one app, which stay in each app's `test/support/`.

## 2. Public interface

| Entry point                     | Kind     | Arguments and result                                                                                                                                                      | Exit code or error                                            |
| ------------------------------- | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| `Vf.TestRepo.template/0`        | function | `()`. Returns the path of the template, building it on first use in the VM.                                                                                               | A git failure while building raises (§5)                      |
| `Vf.TestRepo.copy/1`            | function | `(dest)`. Copies the template to `dest`, which must not exist, and returns `dest`. Creates the parent directories.                                                        | `ArgumentError` when `dest` exists (§5)                       |
| `Vf.TestRepo.reset/0`           | function | `()`. Forgets the template, so the next `template/0` builds a new one. Returns `:ok`.                                                                                     | None                                                          |
| `Vf.TestRepo.git!/2`            | function | `(dir, args)`. Runs git in `dir` and returns its output, trimmed.                                                                                                         | `RuntimeError` when git exits non-zero (§5)                   |
| `Vf.TestRepo.Tmp.dir/1`         | function | `(name)`. Returns a path under the run's root, with a random suffix. Creates nothing, except the run's root on the first call of the run.                                 | None                                                          |
| `Vf.TestRepo.Tmp.root/0`        | function | `()`. Returns the run's root, `vf-test-<random>` under `System.tmp_dir!/0`. The first call creates it, sweeps the dead runs' roots, and registers its removal at VM exit. | `System.tmp_dir!/0` raises when no temporary directory exists |
| `Vf.TestRepo.Tmp.remove/1`      | function | `(root)`. Removes the root and everything under it. A root that is already gone is not an error.                                                                          | None; a failed removal is ignored                             |
| `Vf.TestRepo.Tmp.sweep/0`       | function | `()`. Removes the `vf-test-*` roots whose owner process is no longer alive. Returns `:ok`.                                                                                | `File.rm_rf!/1` raises when a removal fails                   |
| `Vf.TestRepo.Tmp.remove_root/1` | function | Called by the VM at exit with the exit status. Removes this run's root. No test calls it.                                                                                 | None                                                          |

The app adds no command to `vf`.

Modules that tests import:

- `Vf.TestRepo`, aliased or called by name. `copy/1` is called from 21 test files, `git!/2` from 30, `template/0` from 2 and `reset/0` from 1. The callers are the tests of the 17 apps that list `vf_testrepo` in `mix.exs`.
- `Vf.TestRepo.Tmp`, aliased in 44 test files, for `dir/1`. `root/0`, `remove/1` and `sweep/0` are called from `test/vf/test_repo/tmp_test.exs`.

## 3. Behaviour

| Rule | Statement                                                                                                                                                                                                                           | Enforced in                                                | Tested in                                                                                                                                                                          |
| ---- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| R1   | `template/0` builds the template once per VM. The path is kept in `:persistent_term`. Concurrent first callers take one lock, so one build runs and all of them get its path.                                                       | `lib/vf/test_repo.ex` `template/0`, `build_once/0`         | `test/vf/test_repo/concurrency_test.exs` "concurrent first callers build one template, and all of them get it"; `test/vf/test_repo_test.exs` "every caller gets the same template" |
| R2   | The template is one repository on `main`, with one commit that adds `README.md` containing "hello". Its local identity is `vf test` and `test@vf.invalid`, and its `commit.gpgsign` is `false`.                                     | `lib/vf/test_repo.ex` `make/0`                             | `test/vf/test_repo_test.exs` "the template is one repository on main, with one commit"                                                                                             |
| R3   | `copy/1` raises `ArgumentError` when the destination exists. Otherwise it creates the parent directories and copies the template, with its history, to the destination.                                                             | `lib/vf/test_repo.ex` `copy/1`                             | `test/vf/test_repo_test.exs` "a copy refuses a destination that exists"; "a copy is an independent repository with the template's history"                                         |
| R4   | `reset/0` erases the stored template path, so the next `template/0` builds again.                                                                                                                                                   | `lib/vf/test_repo.ex` `reset/0`                            | `test/vf/test_repo/concurrency_test.exs` (calls `reset/0` first, so the build runs under the test)                                                                                 |
| R5   | `git!/2` runs git in `dir`, returns its output with surrounding whitespace removed, and raises `RuntimeError` with the arguments, the exit code and the output when git exits non-zero.                                             | `lib/vf/test_repo.ex` `git!/2`                             | `test/vf/test_repo_test.exs` "git! runs git in a directory, and raises when git fails"                                                                                             |
| R6   | `Tmp.dir/1` returns `<root>/<slug>-<random>`, where the slug is the name with each run of non-alphanumeric characters replaced by `-`, cut to 40 characters. It creates nothing.                                                    | `lib/vf/test_repo/tmp.ex` `dir/1`, `slug/1`, `random/0`    | `test/vf/test_repo/tmp_test.exs` "a dir is under the run's root, unique, and not created"                                                                                          |
| R7   | The first call of a run creates `<System.tmp_dir!>/vf-test-<random>`, writes the VM's OS process id into its `owner` file, sweeps the dead runs, and registers `remove_root/1` to run at VM exit. Later calls return the same root. | `lib/vf/test_repo/tmp.ex` `root/0`, `make_root/0`          | `test/vf/test_repo/tmp_test.exs` "the root of the run holds the owner's process id"                                                                                                |
| R8   | `Tmp.sweep/0` removes a `vf-test-*` root whose `owner` process is no longer alive (`kill -0` fails). It keeps a root whose owner is alive, and a root with no `owner` file.                                                         | `lib/vf/test_repo/tmp.ex` `sweep/0`, `live?/1`, `alive?/1` | `test/vf/test_repo/tmp_test.exs` "sweep removes the roots of dead runs, and keeps live and owner-less roots"                                                                       |
| R9   | `Tmp.remove/1` removes a root and everything under it. A root that is already gone is not an error.                                                                                                                                 | `lib/vf/test_repo/tmp.ex` `remove/1`                       | `test/vf/test_repo/tmp_test.exs` "remove takes a root and everything under it, and a root that is gone is fine"                                                                    |

## 4. State and files

The app writes files only under the system temporary directory, and holds two `:persistent_term` keys in the VM.

| Location                                          | Kind                                              | Written by                                        | When                                                                |
| ------------------------------------------------- | ------------------------------------------------- | ------------------------------------------------- | ------------------------------------------------------------------- |
| `<tmp>/vf-test-<random>/`                         | run root directory                                | `Vf.TestRepo.Tmp.root/0`                          | the first call of the run; removed by `remove_root/1` at VM exit    |
| `<tmp>/vf-test-<random>/owner`                    | file holding the VM's OS process id               | `Vf.TestRepo.Tmp.make_root/0`                     | with the root; read by `sweep/0` to tell a live run from a dead one |
| `<root>/vf-template--<random>/`                   | git repository: one `main` commit, local identity | `Vf.TestRepo.make/0`, through `template/0`        | once per VM, on the first `template/0`                              |
| The path a caller gives to `copy/1`               | git repository, a copy of the template            | `Vf.TestRepo.copy/1`                              | per call. Removed with the root only when it lies under the root    |
| `:persistent_term` key `{Vf.TestRepo, :template}` | the template's path, in the VM                    | `template/0`, `build_once/0`; erased by `reset/0` | after the first build                                               |
| `:persistent_term` key `{Vf.TestRepo.Tmp, :root}` | the run root's path, in the VM                    | `Vf.TestRepo.Tmp.make_root/0`                     | after the first call of the run                                     |

## 5. Errors

| Shape           | When                                                            | Text the user sees                     |
| --------------- | --------------------------------------------------------------- | -------------------------------------- |
| `ArgumentError` | R3: `copy/1` to a destination that exists                       | `<dest> already exists`                |
| `RuntimeError`  | R5: `git!/2` with a non-zero exit, and any git step of `make/0` | `git <args> failed (<code>): <output>` |
| `File.Error`    | R8: `sweep/0` cannot remove a dead root                         | The `File.rm_rf!/1` message            |

The template build raises before it stores a path, so the next `template/0` tries again. `copy/1` does not catch the template's error.

## 6. Dependencies

- **Depends on:** none. `mix.exs` lists only `excoveralls`, for dev and test.
- **Used by (test only):** `vf`, `vf_changelog`, `vf_cli`, `vf_commit`, `vf_composite`, `vf_config`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_repo`, `vf_schema`, `vf_sign` and `vf_spool`. Each lists `vf_testrepo` with `only: :test`.

Checked against every `apps/*/mix.exs`. `vf_interface`, `vf_test_mock` and `vf_waka` do not list it. No file under `lib/` of another app refers to `Vf.TestRepo`.

## 7. Decisions

- ADR-E01: the boundaries are enforced by the test-only dependency on `vf_testrepo`. This app is that dependency, and it has no umbrella dependency of its own.
- ADR-E02: the app uses the standard library and the git command only, and no Hex package.

## 8. Tests

- Run: `cd apps/vf_testrepo && MIX_ENV=test mix coveralls` (the gate is 100%). The app has no `test/support/` directory.
- `test/test_helper.exs`: `ExUnit.start()` only.
- `test/vf/test_repo_test.exs` (async): the template, the copy, `git!/2` and the refusal of an existing destination. Each test takes a directory from `Vf.TestRepo.Tmp`.
- `test/vf/test_repo/concurrency_test.exs` (not async, because it resets the template): eight tasks call `template/0` at once.
- `test/vf/test_repo/tmp_test.exs` (async): `remove/1`, `dir/1`, the owner file of the root, and `sweep/0`. The sweep test writes its own dead, live and owner-less roots, and removes them in `on_exit`.
- No fixtures.
- Not covered: `remove_root/1` at VM exit, which is excluded from coverage with `coveralls-ignore` (`lib/vf/test_repo/tmp.ex`); a template build that fails, because no test makes git fail inside `make/0`; a VM that is killed, where only the sweep that follows is tested.

## 9. Not built and known gaps

- `git!/2` and `make/0` run git with `System.cmd("git", ...)` (`lib/vf/test_repo.ex:59-65, 74-79`), not through `Vf.Exec`. ARCHITECTURE.md §2 says git is spawned only through `Vf.Exec`, and ADR-E17 says the same. The app is test support, but its calls contradict both.
- The hermetic `TestEnv` named in ARCHITECTURE.md §9 (it pins `VF_STATE_DIR` and `HOME` to a temporary directory) is not built. `apps/vf_sign/test/test_helper.exs:4-12` sets `HOME`, the XDG and global git configuration by itself.
- `FakeGit` and `FakeSink`, named in ARCHITECTURE.md §2, are not built.
- Four other apps repeat the git runner that `git!/2` provides: `apps/vf_repo/test/support/test_repo.ex:31`, `apps/vf_cli/test/support/cli_support.ex:109`, `apps/vf_config/test/support/test_repo.ex:96` and `apps/vf_git/test/support/test_repo.ex:48`. Those runners do not raise with the same message.
