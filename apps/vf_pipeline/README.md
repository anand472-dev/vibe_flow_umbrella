# vf_pipeline

The one pipeline that every state-changing command runs. `Vf.Pipeline.run/3` resolves the repository, runs preflight, runs the reconcile slot and the action, records the run as one batch frame in the spool, kicks the flush, and returns the exit code. The app starts no process. It reaches the outside only through the options of `run/3` (the spool, the interrupt count, the kick, the reconcile slot, the policy and the waka builder), so the entry app supplies the real parts. The reconcile slot and the waka builder default to doing nothing, and neither is built. Version 0.1.0. Status: built.

## Public entry points

- `Vf.Pipeline.run/3`: `run(action, argv, opts)` returns the exit code. Its options are `:spool`, `:interrupts`, `:kick`, `:reconcile`, `:waka`, `:policy`, `:warnings`, `:cwd`, `:env`, `:actor`, `:machine` and `:vf_version`.
- `Vf.Pipeline.sanitise/2`: makes an argument list safe to record. It replaces the value after a secret flag and strips the userinfo from URLs.
- `Vf.Pipeline.Emit`: `emit/3` and `emit_flow/3` add an event that an action produced to its run's context.
- `Vf.Pipeline.Spool`: the behaviour that the `:spool` option expects, with `write_batch/2`.

The `Vf.Pipeline.Action` behaviour and the `Vf.Pipeline.Cx` context are defined in `vf_interface`.

## Depends on

- `vf_interface`, `vf_schema`, `vf_config`, `vf_git`
- Test only: `vf_testrepo`

## Used by

- `vf`, `vf_cli`, `vf_commit`, `vf_composite`, `vf_flow`, `vf_release`

## Tests

`cd apps/vf_pipeline && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_pipeline.md](../../design/vf_pipeline.md) covers the run order, the `Action` contract and the record step. [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 6 gives the data flow of a state-changing command.
