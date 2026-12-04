# vf_ledger

The attestation ledger of `vf`: one git note per attested commit, under the notes ref that `Vf.Ledger.notes_ref/0` returns (`refs/notes/vibeflow`), with one attestation per line, and a derived JSON cache of those notes. Git is reached through a `Vf.Git.Backend` module that the caller passes in, so the app names no git implementation. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Ledger`: the reads `notes_ref/0`, `tip/1`, `list/1`, `read/2`, `health/2` and `patch_id/2`, and the three steps of a write: `stage_note/2`, `write_in_tx/3` and `discard/2`. The caller builds the struct `%Vf.Ledger{root, backend, env}`.
- `Vf.Ledger.read/2`: the attestations in one commit's note.
- `Vf.Ledger.stage_note/2`: builds the note at a temporary ref named by the event id. `write_in_tx/3` lands it in a branch's ref transaction, and `discard/2` removes it when that transaction does not land.
- `Vf.Ledger.Note`: `encode/1` and `decode/1`. A note holds one attestation per line, each as single-line JSON with sorted keys. `decode/1` returns `{:malformed, line}` for the first line that does not parse, so a note is never read in part.
- `Vf.Ledger.Cache`: the derived cache at `<state>/state/attested.json`, with `open`, `upsert`, `lookup`, `by_patch`, `delete`, `missing` and `rebuild`. The caller gives the state path.

## Depends on

- `vf_interface`, `vf_schema`
- Test only: `vf_git`, `vf_testrepo`

## Used by

- `vf`, `vf_commit`, `vf_composite`, `vf_flow`

## Tests

`cd apps/vf_ledger && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`). Its fixtures are in `test/fixtures/`.

## Design

No design document covers `vf_ledger`. Its dependency edges are in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 1 and the changes of 2026-12-03. The notes ref is recorded in [DECISIONS.md](../../design/DECISIONS.md) as ADR-E12.
