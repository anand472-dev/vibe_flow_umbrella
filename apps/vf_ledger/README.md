# vf_ledger

`vf_ledger` is the attestation ledger of `vf`: one note per attested commit, held under the notes ref that `Vf.Ledger.notes_ref/0` returns, with one attestation per line of each note, plus a derived JSON cache of those notes. Git is reached through a `Vf.Git.Backend` module that the caller passes in, so the app names no git implementation. Status: built.

## Public entry points

- `Vf.Ledger`: the reads `tip/1`, `list/1`, `read/2`, `health/2` and `patch_id/2`, and the three-step write `stage_note/2`, `write_in_tx/3` and `discard/2`. Callers build the struct `%Vf.Ledger{root, backend, env}` themselves.
- `Vf.Ledger.read/2`: the attestations in one commit's note.
- `Vf.Ledger.stage_note/2`: builds the note at a temporary ref named by the event id. `write_in_tx/3` lands it in a branch's ref transaction, and `discard/2` removes it when that transaction did not land.
- `Vf.Ledger.Note.encode/1` and `decode/1`: one attestation per line, as single-line JSON with sorted keys. `decode/1` returns `{:malformed, line}` for the first bad line, so a note is never read in part.
- `Vf.Ledger.Cache`: `open/2`, `upsert/3`, `lookup/2`, `missing/2` and `rebuild/2` for the derived cache at `<state>/state/attested.json`. The caller gives the state path. Resolving `VF_STATE_DIR` is not built yet.

## Depends on

`vf_interface`, `vf_schema`. Test only: `vf_git`, `vf_testrepo`.

## Used by

`vf_flow` (calls `Vf.Ledger.read/2`).

## Tests

Run `mix test` in `apps/vf_ledger`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No `design/vf_ledger.md` exists. Nearest design document: [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md), §1, the dependency edges. The C07 spec is not in `design/`.
