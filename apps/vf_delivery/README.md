# vf_delivery

The delivery of spooled events to the sinks (C05): it opens the sinks that the user file declares, runs the flush pass, and starts the flush kick. It holds the `otlp` and `transporter` sinks, which write files and make no network request, and the `vf flush` pipeline action. The app starts no process. Version 0.1.0. Status: built for the two file sinks, the flush pass, the breaker, the lock, the kick and `vf flush`. Not built: the backlog lines, the prune and the live transporter (see Design).

## Public entry points

- `Vf.Delivery`: `path_env/1` and `state_dir/1` (read the environment), `open/2` (a sink declaration and the state directory; an unknown kind is `{:error, {:unsupported, kind}}`), `flush/4` (one pass over the spool) and `flush_kick/1` (starts `vf flush --background` detached; it never waits and never fails).
- `Vf.Delivery.Flush`: `vf flush [--background] [--retry-now]`. A pipeline action with no mutation, so it records no event. `--background` takes `flush.lock` and has a 30 second budget. `--retry-now` clears the breakers first.
- `Vf.Delivery.OTLPFile` and `Vf.Delivery.TransporterFile`: the `Vf.Delivery.Sink` implementations. Each `send/2` appends one line per event of its kind and syncs the file before it returns.
- `Vf.Delivery.FlushReport`: the result of a pass (`delivered`, `failed`, `stopped`).

## Depends on

- `vf_interface` (the `Vf.Delivery.Sink` and `Vf.Pipeline.Action` behaviours, and `Vf.Pipeline.Cx`), `vf_config` (the sink declarations and the user file), `vf_schema` (the envelope and UUIDs), `vf_spool` (the spool and its path environment)
- Test only: `vf_testrepo`

## Used by

- `vf`: routes `vf flush` to `Vf.Delivery.Flush`, and gives `Vf.Delivery.flush_kick/1` to `vf_pipeline` as the kick after a recorded run.

## Tests

`cd apps/vf_delivery && mix test` (74 `test` declarations). Minimum coverage: 100 (`coveralls.json`, which skips `test/support/`).

## Design

- [design/ARCHITECTURE.md](../../design/ARCHITECTURE.md): the shape of the umbrella (§1) and the supervision (§4).
- [design/specs/vf_interface/C05-vf_delivery.md](../../design/specs/vf_interface/C05-vf_delivery.md): the app's spec.

Not built, in the spec's words where the code differs from it:

- Backlog lines: C05 says "`backlog` prints one line per sink whose breaker is open". There is no `backlog` function. `vf doctor` prints "delivery backlog: not built in this build".
- Prune: C05 says "delivered rows older than 30 days" are pruned. No code deletes an event, and compaction is not built (`vf_spool`).
- File sink kind: C05 names a `file` kind. `design/vf_interface.md` (D-sinks) says "There is no generic file kind". The code has `otlp` and `transporter` only.
- File sink lock: C05 says "Lock timeout returns `{:error, sink_error()}`". The file sinks append without a lock. `Vf.Delivery.Lock` guards `flush.lock` only.
- Claim: C05 says "Send happens outside the claim." The pass holds its lease across the sends of one pass.
- Flusher: ARCHITECTURE §4 names a `Vf.Delivery.Flusher` GenServer. It "is not built" (`apps/vf/lib/vf/application.ex`).
- Live transporter, HTTP and WakaTime sinks: post-MVP (C05, Out of scope).
- Windows detach: C05 says it "has no Elixir answer". The kick starts `nohup` through `/bin/sh` only.
- Dependencies: ARCHITECTURE §1 names `vf_telemetry` and `vf_waka`. Neither is in `mix.exs`, and `vf_telemetry` is not built.
- `flush_kick`: C05 gives `flush_kick(PathEnv.t(), [SinkKey.t()])`. The code takes the environment map only.
