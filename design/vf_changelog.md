# vf_changelog

Status: built as a library. No command and no other app calls it yet. Checked against `apps/vf_changelog` on 2026-12-04.

## 1. Purpose

`vf_changelog` writes changelog entries and computes the version of a release. `Vf.Changelog.record/2` puts one bullet at the end of the `## Unreleased` section of a changelog file that the caller names. `latest_version/1` and `next_version/2` compute the version from the `vMAJOR.MINOR.PATCH` tag names that the caller passes in. The app runs no git and starts no process: `apps/vf_changelog/mix.exs` has no `application` callback. It owns the entry format, the bump rule and the version arithmetic. It does not read tags from git, choose the topic of a change or decide when a release is cut. The `integrate` step that would use it is not built (`apps/vf/lib/vf/help.ex:450`).

## 2. Public interface

| Entry point                         | Kind     | Arguments and result                                                                                             | Exit code or error                                                                 |
| ----------------------------------- | -------- | ---------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `Vf.Changelog.record/2`             | function | `(path, entry)` writes the bullet and returns `:ok`; a missing file is created first                             | `{:error, posix}` from reading or writing the file, such as `:enoent` or `:eisdir` |
| `Vf.Changelog.latest_version/1`     | function | `(tags)` returns `{major, minor, patch}`, the highest tag that matches, or `{0, 0, 0}` when none matches         | none; a tag that does not match is ignored                                         |
| `Vf.Changelog.release_bump/1`       | function | `(entries)` returns the highest bump of the entries, or `nil` for an empty list                                  | none                                                                               |
| `Vf.Changelog.next_version/2`       | function | `({major, minor, patch}, bump)` returns the version after the bump                                               | none                                                                               |
| `Vf.Changelog.bump_for/1`           | function | `(entry)` returns the entry's recorded bump, or the default bump of its topic                                    | none                                                                               |
| `Vf.Changelog.format/1`             | function | `(entry)` returns `- <bump>: <summary> (<topic>, PR #<n>)`, without a line break                                 | none                                                                               |
| `Vf.Changelog.Entry.new/1`          | function | `(attrs)` builds the struct `%Vf.Changelog.Entry{summary, bump, topic, pr}` from a map, and validates each field | `{:error, reason}`, where the reason is one of the six shapes in section 5         |
| `Vf.Changelog.Entry.default_bump/1` | function | `(topic)` returns the default bump of one of the eight topics                                                    | `Map.fetch!` raises `KeyError` for any other value                                 |

## 3. Behaviour

| Rule | Statement                                                                                                                                                                               | Enforced in                                                   | Tested in                                                                                               |
| ---- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| R1   | `bump_for/1` returns the entry's recorded bump when it has one, and the default bump of its topic when the bump is nil.                                                                 | `apps/vf_changelog/lib/vf/changelog.ex:36-37`                 | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "bump_for/1")                                  |
| R2   | The default bump is `:minor` for `feature`, and `:patch` for `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore` and `nfr`.                                                              | `apps/vf_changelog/lib/vf/changelog/entry.ex:15-24, 76`       | `apps/vf_changelog/test/vf/changelog/entry_test.exs` (describe "default_bump/1")                        |
| R3   | `release_bump/1` returns the highest bump among the entries, ranked `:patch` < `:minor` < `:major`, and `nil` when there are no entries.                                                | `apps/vf_changelog/lib/vf/changelog.ex:29, 43-49`             | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "release_bump/1")                              |
| R4   | `latest_version/1` returns the highest tag that matches `vX.Y.Z` with numbers that have no leading zero. Other tags are ignored, and `{0, 0, 0}` is returned when none matches.         | `apps/vf_changelog/lib/vf/changelog.ex:55-59, 93-100`         | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "latest_version/1")                            |
| R5   | `next_version/2` gives `{M + 1, 0, 0}` for a major bump, `{M, m + 1, 0}` for a minor bump and `{M, m, p + 1}` for a patch bump.                                                         | `apps/vf_changelog/lib/vf/changelog.ex:65-68`                 | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "next_version/2")                              |
| R6   | `format/1` returns `- <bump>: <summary> (<topic>, PR #<pr>)`, and the bump is the one `bump_for/1` gives.                                                                               | `apps/vf_changelog/lib/vf/changelog.ex:74-77`                 | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "format/1")                                    |
| R7   | `Entry.new/1` trims the summary. It refuses a summary that is not a string (`:invalid_summary`), a blank one (`:empty_summary`) and one that holds a line break (`:multiline_summary`). | `apps/vf_changelog/lib/vf/changelog/entry.ex:63-70, 78-88`    | `apps/vf_changelog/test/vf/changelog/entry_test.exs` (describe "new/1")                                 |
| R8   | `Entry.new/1` accepts a bump of `nil`, `:major`, `:minor` or `:patch`, and refuses any other value with `:invalid_bump`.                                                                | `apps/vf_changelog/lib/vf/changelog/entry.ex:90-92`           | `apps/vf_changelog/test/vf/changelog/entry_test.exs` (describe "new/1")                                 |
| R9   | `Entry.new/1` accepts only the eight topics, and refuses any other value with `:invalid_topic`.                                                                                         | `apps/vf_changelog/lib/vf/changelog/entry.ex:25, 94-95`       | `apps/vf_changelog/test/vf/changelog/entry_test.exs` (describe "new/1")                                 |
| R10  | `Entry.new/1` accepts a PR number that is a positive integer, and refuses any other value with `:invalid_pr`.                                                                           | `apps/vf_changelog/lib/vf/changelog/entry.ex:97-98`           | `apps/vf_changelog/test/vf/changelog/entry_test.exs` (describe "new/1")                                 |
| R11  | `record/2` puts the bullet after the last non-blank line of the `## Unreleased` section. The section ends at the next line that starts with `# ` or `## `.                              | `apps/vf_changelog/lib/vf/changelog.ex:116-120, 135-155, 159` | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "record/2")                                    |
| R12  | A missing file is created with `# Changelog`, a blank line and `## Unreleased`, and the bullet goes into that section.                                                                  | `apps/vf_changelog/lib/vf/changelog.ex:30, 88, 102-107`       | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "record/2")                                    |
| R13  | A file without a `## Unreleased` section gets one after its first `# ` title, or at the top when it has no title.                                                                       | `apps/vf_changelog/lib/vf/changelog.ex:124-133`               | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "record/2")                                    |
| R14  | `record/2` keeps every other line of the file as it was, split and joined on `\n`.                                                                                                      | `apps/vf_changelog/lib/vf/changelog.ex:109-114`               | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "record/2")                                    |
| R15  | `record/2` returns the error of the read or the write as `{:error, posix}`. A path whose directory is missing gives `:enoent`, and a path that is a directory gives `:eisdir`.          | `apps/vf_changelog/lib/vf/changelog.ex:85-91, 102-107`        | `apps/vf_changelog/test/vf/changelog_test.exs` (describe "record/2", the `:enoent` and `:eisdir` cases) |

## 4. State and files

| Location                                                                                                                              | Kind | Written by                               | When                                                       |
| ------------------------------------------------------------------------------------------------------------------------------------- | ---- | ---------------------------------------- | ---------------------------------------------------------- |
| The `path` argument of `record/2` (normally `CHANGELOG.md` at the repository root, per `apps/vf_changelog/lib/vf/changelog.ex:14-15`) | file | `Vf.Changelog.record/2` (`File.write/2`) | each time an entry is recorded; created when it is missing |

The app reads no environment variable, runs no git command and writes no other file.

## 5. Errors

| Shape                                                          | Where                   | Meaning                                               | Text                              |
| -------------------------------------------------------------- | ----------------------- | ----------------------------------------------------- | --------------------------------- |
| `{:error, :enoent}`, `{:error, :eisdir}` and other posix atoms | `Vf.Changelog.record/2` | The file cannot be read or written                    | None. The library prints nothing  |
| `:invalid_summary`                                             | `Entry.new/1`           | The summary is not a string                           | None; the caller chooses the text |
| `:empty_summary`                                               | `Entry.new/1`           | The summary is blank after trimming                   | None                              |
| `:multiline_summary`                                           | `Entry.new/1`           | The summary contains `\n` or `\r`                     | None                              |
| `:invalid_bump`                                                | `Entry.new/1`           | The bump is not `:major`, `:minor`, `:patch` or `nil` | None                              |
| `:invalid_topic`                                               | `Entry.new/1`           | The topic is not one of the eight topics              | None                              |
| `:invalid_pr`                                                  | `Entry.new/1`           | The PR number is not a positive integer               | None                              |

No command maps these shapes to exit codes yet.

## 6. Dependencies

- **Depends on:** no runtime dependency. The app uses the standard library only (`Regex`, `File`, `String`, `Enum`).
- **Used by:** none. No `mix.exs` under `apps/` lists `vf_changelog`, and no module in another app calls `Vf.Changelog` (checked by grep of `apps/*/lib` and `apps/*/test`).
- **Test only:** `vf_testrepo`, declared in `apps/vf_changelog/mix.exs`. Its `Vf.TestRepo.Tmp` gives the `record/2` tests a temporary directory (`apps/vf_changelog/test/vf/changelog_test.exs:3, 118`).

## 7. Decisions

- ADR-E01 (amended 2026-12-04): the app is one of the 21 directories under `apps/`. Its semver computation came from `vf_semver`, which was superseded on 2026-12-03.
- ADR-E02: the app uses the standard library only.
- ADR-E09: coverage is checked per app with `excoveralls`, at 100 for this app.

## 8. Tests

- Run: `cd apps/vf_changelog && MIX_ENV=test mix coveralls` (the gate is 100%; `apps/vf_changelog/coveralls.json` skips `test/support/`).
- Test files, with the number of tests in each:
  - `test/test_helper.exs`: starts ExUnit.
  - `test/vf/changelog_test.exs` (27): `bump_for/1`, `release_bump/1`, `latest_version/1`, `next_version/2`, `format/1`, and `record/2`. The `record/2` cases write to a directory of the test.
  - `test/vf/changelog/entry_test.exs` (13): `Entry.new/1` and `Entry.default_bump/1`.
- Fixtures: `Vf.TestRepo.Tmp` from `vf_testrepo`, which gives each `record/2` test a temporary directory. The app has no `test/support/` directory.
- Not covered: nothing is excluded from the coverage gate. No test runs a command, since no command calls the app.

## 9. Not built and known gaps

- No command or app calls the library. `vf integrate` says that its changelog step is not built (`apps/vf/lib/vf/help.ex:450`).
- The bump rule is recorded in the moduledoc of `Entry` (`apps/vf_changelog/lib/vf/changelog/entry.ex:6-10`) and of `Vf.Changelog` (`apps/vf_changelog/lib/vf/changelog.ex:10-11`). `design/DECISIONS.md` has no record of it.
- The moduledoc of `Vf.Changelog` says the current version is the highest tag "on `master`" (`apps/vf_changelog/lib/vf/changelog.ex:5-6`). The library does not choose a branch. The caller passes the tag names, and no caller exists yet.
