# vf_spool

The spool of `vf`: the directory of event segments. It opens the directory for writing, taking the writer lock and running the schema migration gate, or read-only, which creates nothing. It writes each run's events as one batch frame that ends in an `fsync`, and it reads them back, dropping a torn tail. The state directory comes from environment values that the caller reads (`Vf.Spool.PathEnv`). Compaction is not built. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Spool.open_spool/1`: opens the spool for writing. A failure is a record error, which `vf` reports with exit 75. The optional second argument takes `:sync`, the call that ends each frame; tests use it.
- `Vf.Spool.open_spool_read_only/1`: opens the spool without creating anything.
- `Vf.Spool.write_batch/2`: writes one batch frame. It returns `:ok` only once the frame is durable.
- `Vf.Spool.read_events/1`: reads the events back.
- `Vf.Spool.close/1`: releases the writer lock.
- `Vf.Spool.detect/1`: decides the actor from a `Vf.Spool.ActorInput` that the caller fills.
- `Vf.Spool.PathEnv`: `fetch_state_dir/2` and `state_dir/2`. On Unix the order is `VF_STATE_DIR`, then `XDG_STATE_HOME/vf`, then `~/.local/state/vf`. On Windows it is `VF_STATE_DIR`, then `LOCALAPPDATA\vf`, then `~/.local/state/vf`.
- `Vf.Spool.Frame`: `encode/1` and `decode/1` for the two-line frame.

## Depends on

- `vf_schema`
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_delivery`

## Tests

`cd apps/vf_spool && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

No design document covers `vf_spool`. The record step that writes to the spool is described in [vf_pipeline.md](../../design/vf_pipeline.md), and the app's place in the dependency graph is in [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 1.
