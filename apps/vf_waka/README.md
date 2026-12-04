# vf_waka

The boundary between `vf` and an external transporter that sends waka heartbeats. In this build it is a stub. `Vf.Transport.Exec`, the live adapter that would run the transporter as a child process, refuses every batch with `{:error, {:not_available, _}}` and starts nothing. The `Vf.Transport` behaviour that it implements is defined in `vf_interface`, and the heartbeat builder is not in the code. Version 0.1.0. Status: stub.

## Public entry points

- `Vf.Transport.Exec.send/2`: refuses the batch as not available in this build.
- `Vf.Transport.Exec.name/1`: returns `"exec"`.

## Depends on

- `vf_interface`

## Used by

- None.

## Tests

`cd apps/vf_waka && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_waka.md](../../design/vf_waka.md) has the transporter contract, with the status "proposed". In this build the `transporter` file sink in `vf_delivery` writes the lines that the transporter reads, in place of this adapter.
