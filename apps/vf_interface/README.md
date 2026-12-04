# vf_interface

Definitions shared by the apps: the behaviours (their callback sets), the types and the structs. It defines the git backend, the pipeline action, the forge adapter, the commit agent, the delivery sink and the transporter. The apps implement these behaviours and call each other through them. The app has no processes and no runtime dependencies. Version 0.2.0. Status: built, definitions only.

## Public entry points

- `Vf.Git.Backend`: the git behaviour, covering status, refs, reflogs, ref transactions, notes, commits, the index and the worktree. Its structs are `Vf.Git.Error`, `RefInfo`, `ReflogEntry`, `CommitInfo` and `NumstatRow`.
- `Vf.Pipeline.Action`: the behaviour of a state-changing command: `name/0`, `needs/0`, `mutation/0`, `preflight/1` and `act/1`.
- `Vf.Pipeline.Cx`: the context of one run. `say/2` adds text to the run's standard output.
- `Vf.Forge`: the forge adapter behaviour, and the functions `parse_remote/1` (owner, name, host and port of a remote URL), `detect/2` (the flavour of a remote, with an optional hint) and `flavour_from_name/1`. Its structs are `Vf.Forge.Capabilities` and `Vf.Forge.ForgeRepo`.
- `Vf.Commit.Agent`: the behaviour of a commit-message agent. `validate/2` and `validate/3` check a message.
- `Vf.Delivery.Sink`: the behaviour of a delivery sink.
- `Vf.Transport`: the transporter behaviour. `Vf.Transport.Ack` is its acknowledgement struct.

## Depends on

- None.

## Used by

- `vf_cli`, `vf_commit`, `vf_composite`, `vf_config`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_repo`, `vf_sign`, `vf_test_mock`, `vf_waka`

## Tests

`cd apps/vf_interface && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_interface.md](../../design/vf_interface.md) covers the six behaviours this app defines, their structs, the plain functions they name, and the rules that keep the app free of processes and I/O.
