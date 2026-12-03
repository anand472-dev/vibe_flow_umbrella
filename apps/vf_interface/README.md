# vf_interface

Definitions only, shared by the apps: the behaviours (callback sets), the types and the structs. It defines the git backend, the pipeline action, the forge, the commit agent, the delivery sink and the transporter. Apps implement these behaviours and call each other through them. The app has no processes and no runtime dependencies. Version 0.2.0. Status: built (definitions only).

## Public entry points

- `Vf.Git.Backend`: the git behaviour (status, refs, reflogs, ref transactions, notes, commits, index and worktree calls). Structs: `Vf.Git.Error`, `RefInfo`, `ReflogEntry`, `CommitInfo`, `NumstatRow`.
- `Vf.Pipeline.Action`: the behaviour for a state-changing command: `name/0`, `needs/0`, `mutation/0`, `preflight/1`, `act/1`.
- `Vf.Pipeline.Cx`: the context of one run. `say/2` adds text to the run's standard output.
- `Vf.Forge`: the forge adapter behaviour. Functions: `parse_remote/1` (owner, name, host and port of a remote URL), `detect/2` (the flavour of a remote, with an optional hint) and `flavour_from_name/1`. Structs: `Vf.Forge.Capabilities`, `Vf.Forge.ForgeRepo`.
- `Vf.Commit.Agent`: the commit-message agent behaviour (`name/0`, `binary/0`, `min_version/0`, `build/1`, `parse/1`, `needs_pty/0`). `validate/2` and `validate/3` check a message.
- `Vf.Delivery.Sink`: the delivery sink behaviour.
- `Vf.Transport`: the transporter behaviour. `Vf.Transport.Ack` is the acknowledgement struct.

## Depends on

None.

## Used by

- `vf_cli`, `vf_commit`, `vf_config`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_repo`, `vf_sign`, `vf_test_mock`, `vf_waka`

## Tests

`cd apps/vf_interface && mix test` (64 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[design/vf_interface.md](../../design/vf_interface.md).
