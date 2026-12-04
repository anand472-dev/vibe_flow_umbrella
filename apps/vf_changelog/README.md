# vf_changelog

Changelog entries and the release version. `Vf.Changelog` writes an entry as a bullet under `## Unreleased` in a changelog file, and computes the next version from the `vX.Y.Z` tag names that the caller passes in. It runs no git and starts no process. Each change records its bump (`major`, `minor` or `patch`), or takes the default of its topic; a release applies the highest bump among its entries, once. Version 0.1.0. Status: built as a library. No command or other app calls it yet.

## Public entry points

- `Vf.Changelog.record/2`: `record(path, entry)` writes the entry at the end of the `## Unreleased` section, creating the file when it is missing. Returns `:ok` or `{:error, reason}`.
- `Vf.Changelog.latest_version/1`: the highest `vMAJOR.MINOR.PATCH` tag among the names given, or `0.0.0` when none matches.
- `Vf.Changelog.release_bump/1`: the highest bump among a release's entries, or `nil` when there are none.
- `Vf.Changelog.next_version/2`: applies a bump to a version.
- `Vf.Changelog.bump_for/1`: the bump of an entry, or the default bump of its topic.
- `Vf.Changelog.format/1`: the text of one entry bullet, `- <bump>: <summary> (<topic>, PR #<n>)`.
- `Vf.Changelog.Entry.new/1`: builds an entry and validates each of its fields.
- `Vf.Changelog.Entry.default_bump/1`: `feature` is `:minor`; `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore` and `nfr` are `:patch`.

## Depends on

- None.
- Test only: `vf_testrepo`

## Used by

- None.

## Tests

`cd apps/vf_changelog && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[ARCHITECTURE.md](../../design/ARCHITECTURE.md): section 2 and the changes of 2026-12-03, which give this app the semver computation. The entry format is in [docs/README.md](../../docs/README.md).
