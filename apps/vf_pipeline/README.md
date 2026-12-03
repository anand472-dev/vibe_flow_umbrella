# vf_pipeline

`vf_pipeline` is the one entry point of a command run in `vf` (design C06). `Vf.Pipeline.run/3` resolves the repository, preflights, runs the reconcile slot, runs the action, records one batch frame to the spool, kicks the flush and returns the exit code. The app starts no process. It reaches the outside only through the options of `run/3` (the spool, the interrupt count, the flush kick, the reconcile slot, the policy and the waka builder), so the entry app supplies the real parts. The waka heartbeat builder is not built in this app. Status: built.

## Public entry points

- `Vf.Pipeline.run/3`: `run(action, argv, opts)` returns the exit code. Its options are `:spool`, `:interrupts`, `:kick`, `:reconcile`, `:waka`, `:policy`, `:warnings`, `:cwd`, `:env`, `:actor`, `:machine` and `:vf_version`.
- `Vf.Pipeline.sanitise/2`: makes an argument list safe to record: it replaces the value after a secret flag and strips URL userinfo.
- `Vf.Pipeline.Emit.emit/3` and `emit_flow/3`: add an event that an action produced to its run's context.
- `Vf.Pipeline.Spool`: the behaviour that the `:spool` option expects, `write_batch/2`.

The `Vf.Pipeline.Action` behaviour and the `Vf.Pipeline.Cx` context are defined in `vf_interface`, not in this app.

## Depends on

`vf_interface`, `vf_schema`, `vf_config`, `vf_git`. Test only: `vf_testrepo`.

## Used by

`vf` (`Vf.Main` calls `run/3`), `vf_cli` and `vf_flow`. Both `vf_cli` and `vf_flow` use `Vf.Pipeline.Emit`.

## Tests

Run `mix test` in `apps/vf_pipeline`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

No `design/vf_pipeline.md` exists. Nearest design document: [C06 spec](../../design/specs/vf_interface/C06-vf_pipeline.md).
