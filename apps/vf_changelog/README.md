# vf_changelog

Changelog entries and the semver computation of a release. `Vf.Changelog` writes an entry as a bullet under `## Unreleased` in a changelog file, and it computes the next version from the `vX.Y.Z` tag names that the caller passes in. It never runs git and starts no process. Each change records its own bump (`major`, `minor` or `patch`); when it records none, the default bump of its topic applies. A release takes the highest bump among its entries and applies it once. Version 0.1.0. Status: built as a library. No command or other app calls it yet.

## Public entry points

- `Vf.Changelog.record/2`: `record(path, entry)` writes the entry at the end of the `## Unreleased` section, creating the file if it is missing. Returns `:ok` or `{:error, reason}`.
- `Vf.Changelog.latest_version/1`: the highest `vMAJOR.MINOR.PATCH` tag among the names given; `0.0.0` when none matches.
- `Vf.Changelog.release_bump/1`: the highest bump among a release's entries; `nil` when there are none.
- `Vf.Changelog.next_version/2`: applies a bump to a version tuple.
- `Vf.Changelog.bump_for/1`: the bump of an entry, or the default bump of its topic.
- `Vf.Changelog.format/1`: the text of one entry bullet.
- `Vf.Changelog.Entry.new/1`: builds an entry and validates every field.
- `Vf.Changelog.Entry.default_bump/1`: `feature` is `:minor`; `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore` and `nfr` are `:patch`.

## Depends on

None.

## Used by

None.

## Tests

`cd apps/vf_changelog && mix test` (40 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[design/ARCHITECTURE.md](../../design/ARCHITECTURE.md): §2, the changes of 2026-12-03. No `design/vf_changelog.md` exists.
