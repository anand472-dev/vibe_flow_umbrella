# vf_schema

The wire contract that the apps share when they record and deliver events. It holds the origin, id and hash rules, the event envelope v1 with its JSON encoding, the payload structs of the nine event kinds, the actor struct, UUIDv7 ids, and the spool schema with its migrations. It does no git I/O and reads no policy. It uses only the standard library and OTP's `:crypto`. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Schema`: `repo_id/2`, `human_id/2` and `machine_id/2` (the hashed ids), `normalise_origin/1` and `schema_version/0`.
- `Vf.Schema.Envelope`: `to_json/1` and `from_json/1` for envelope v1.
- `Vf.Schema.Kinds`: the payload structs of the nine kinds (`Command`, `Debug`, `Flow`, `Commit`, `Gate`, `TestRun`, `Reconcile`, `Trace` and `Waka`), and the records nested in them.
- `Vf.Schema.Actor`: the actor struct.
- `Vf.Schema.UUID.v7/0`: a new UUIDv7 text, for an event id.
- `Vf.Schema.Spool`: `migrations/0`, `migrate/1`, `check_version/1` and `stored_version/1`.

## Depends on

- None.
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_ledger`, `vf_pipeline`, `vf_spool`

## Tests

`cd apps/vf_schema && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_schema.md](../../design/vf_schema.md) covers the wire contract: the origin and hashed id rules, the envelope v1 rules, the payload kinds, and the spool's schema version and migrations.
