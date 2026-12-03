# vf_waka

`vf_waka` is meant to hand waka heartbeats to an external transporter (design C21). In this build it is a stub. `Vf.Transport.Exec`, the live adapter that would run the transporter as a child process, refuses every batch with `{:error, {:not_available, _}}` and starts nothing (ADR-E11). The heartbeat builder that the design also places in this app (C20) is not in the code. Status: stub.

## Public entry points

- `Vf.Transport.Exec.send/2`: refuses the batch as not available in this build.
- `Vf.Transport.Exec.name/1`: returns `"exec"`.

The `Vf.Transport` behaviour is defined in `vf_interface`.

## Depends on

`vf_interface`.

## Used by

None.

## Tests

Run `mix test` in `apps/vf_waka`. Coverage threshold: `minimum_coverage` 100 in `coveralls.json`.

## Design

[C21 spec](../../design/specs/vf_interface/C21-vf_transport.md), status "proposed". The C20 spec is not in `design/`.
