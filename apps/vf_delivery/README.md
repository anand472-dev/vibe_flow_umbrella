# vf_delivery

The delivery of spooled events to sinks. It opens the sinks that the user file declares, runs the flush pass over the spool, and starts the detached flush kick after a recorded run. The two file sinks, `otlp` and `transporter`, append one line per event and make no network request. The app starts no OTP process; the kick starts a detached `vf flush --background` OS process. Version 0.1.0. Status: built for the file sinks, the flush pass, the breaker, the lock, the kick and `vf flush`. Not built: the backlog report, pruning of delivered events, and the HTTP and WakaTime sinks.

## Public entry points

- `Vf.Delivery`: `path_env/1` and `state_dir/1` read the environment. `open/2` opens a sink declaration; an unknown kind is `{:error, {:unsupported, kind}}`. `flush/4` runs one pass over the spool and returns a `Vf.Delivery.FlushReport`. `flush_kick/1` starts `vf flush --background` detached; it never waits and never fails.
- `Vf.Delivery.Flush`: `vf flush [--background] [--retry-now]`. A pipeline action with no mutation, so it records no event. `--background` takes `flush.lock` and has a 30-second budget. `--retry-now` clears the breakers first.
- `Vf.Delivery.OTLPFile` and `Vf.Delivery.TransporterFile`: the `Vf.Delivery.Sink` implementations. Each `send/2` appends one line per event and syncs the file before it returns.
- `Vf.Delivery.FlushReport`: the result of a pass, with `delivered`, `failed` and `stopped`.

## Depends on

- `vf_interface`, `vf_config`, `vf_schema`, `vf_spool`
- Test only: `vf_testrepo`

## Used by

- `vf`, which routes `vf flush` to `Vf.Delivery.Flush` and gives `Vf.Delivery.flush_kick/1` to `Vf.Pipeline.run/3` as its kick.

## Tests

`cd apps/vf_delivery && mix test`. Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

[vf_delivery.md](../../design/vf_delivery.md) is the design of the queue. [ARCHITECTURE.md](../../design/ARCHITECTURE.md) section 4 records that this build has no delivery daemon, and that the kick is a detached OS process.
