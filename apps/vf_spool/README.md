# vf_spool

`vf_spool` is the spool of `vf`: the directory of event segments. It opens the directory for writing (taking the writer lock and running the schema migration gate) or read-only. It writes each run's events as one batch frame that ends in an `fsync`, and it reads them back, dropping a torn tail. The state directory comes from environment values that the caller reads (`Vf.Spool.PathEnv`). Compaction is not built. Status: built.

## Public entry points

- `Vf.Spool.open_spool/1`: opens the spool for writing. A failure is a record error that the CLI reports with exit 75. The second argument takes `:sync`, which tests use.
- `Vf.Spool.open_spool_read_only/1`: opens the spool without creating anything.
- `Vf.Spool.write_batch/2`: writes one batch frame, and returns `:ok` only once the frame is durable.
- `Vf.Spool.read_events/1`: reads the events back.
- `Vf.Spool.close/1`: releases the writer lock.
- `Vf.Spool.detect/1`: decides the actor from a `Vf.Spool.ActorInput` that the caller fills.
- `Vf.Spool.PathEnv`: `fetch_state_dir/2` and `state_dir/2`. On Unix the order is `vf_state_dir` (`VF_STATE_DIR`), then `xdg_state_home` plus `/vf`, then `home` plus `/.local/state/vf`.
- `Vf.Spool.Frame`: `encode/1` and `decode/1` for the two-line frame.

## Depends on

`vf_schema`.

## Used by

`vf` (`Vf.Main` opens and closes the spool for each run).

## Tests

Run `mix test` in `apps/vf_spool`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No `design/vf_spool.md` exists, and the C04 spec is not in `design/`. Nearest design documents: [C06 spec](../../design/specs/vf_interface/C06-vf_pipeline.md), which names C04 (`vf_spool`) as a dependency of the pipeline, and [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md), §1, the dependency edges.
