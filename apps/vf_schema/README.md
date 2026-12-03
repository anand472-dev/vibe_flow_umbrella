# vf_schema

`vf_schema` is the wire contract shared by `vf` and `vfd` (`vfd` is outside this repository). It holds the origin, id and hash rules, the event envelope v1 with its JSON encoding, the payload structs of the nine event kinds, the actor struct, UUIDv7 ids, and the spool schema with its migrations. It does no git I/O and reads no policy. It uses only the standard library and OTP's `:crypto`. Status: built.

## Public entry points

- `Vf.Schema`: `repo_id/2`, `human_id/2` and `machine_id/2` (hashed ids), `normalise_origin/1` and `schema_version/0`.
- `Vf.Schema.Envelope`: `to_json/1` and `from_json/1` for the envelope v1.
- `Vf.Schema.Kinds`: the payload structs for the nine kinds (`Command`, `Debug`, `Flow`, `Commit`, `Gate`, `TestRun`, `Reconcile`, `Trace`, `Waka`).
- `Vf.Schema.Actor`: the actor struct.
- `Vf.Schema.UUID.v7/0`: a new UUIDv7 text for an event id.
- `Vf.Schema.Spool`: `migrations/0`, `migrate/1`, `check_version/1` and `stored_version/1`.

## Depends on

None.

## Used by

`vf_flow`, `vf_ledger`, `vf_pipeline` and `vf_spool`.

## Tests

Run `mix test` in `apps/vf_schema`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No `design/vf_schema.md` exists. Nearest design document: [design/DECISIONS.md](../../design/DECISIONS.md), ADR-E02 (standard library only) and ADR-E04 (SHA-256 hashes). The moduledocs also cite design sections 7.1 and 11.1, which are not in `design/`.
