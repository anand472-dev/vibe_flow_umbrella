# C05 vf_delivery

Migrated from C05-vibe_delivery.md (Rust build). Elixir app(s): vf_delivery.

## Purpose

Move spooled events to sinks, at-least-once, without ever affecting a command's exit code. It owns the delivery
queue (leases, backoff, breaker), the file sink, the flush pass, the background kick, and the backlog and doctor lines.
Not for: recording events (C06, vf_pipeline), sink config loading (C03, vf_config).

## Status

Rust build status: queue complete (M4 queue). File sink, flush pass, `vf flush`, kick, backlog lines built (M4 tracks).
No HTTP or WakaTime sink (SK1/SK2, post-MVP).

## Gaps owned

F5-file-sink, F5-flush-pass, F5-vf-flush-cli (library half), F5-flush-kick, F5-backlog-lines, F5-doctor-delivery
(data half), F5-delivery-queue.

## Depends on / Used by

Depends on: C01 (vf_schema: envelope and tables; the tables have no Elixir layout yet, see Review findings), C03
(vf_config: `sinks`, `keys_in`), C04 (vf_spool: `open_spool`), C20 (vf_waka: `WakaItem` type), C21 (vf_waka:
transporter contract, see Review findings).
Used by: C06 (vf_pipeline: kick after record), C14 (vf_cli: `vf flush`, `vf doctor`).

## Public API (frozen)

```elixir
defmodule Vf.Delivery.Sink do
  @moduledoc "Behaviour for the C05 sink. Implementations: Vf.Delivery.OTLPFile, Vf.Delivery.TransporterFile, test FakeSink."
  @callback kind(sink :: struct()) :: String.t()
  @callback key(sink :: struct()) :: Vf.Config.SinkKey.t()
  @callback send(sink :: struct(), batch :: [Vf.Schema.Envelope.t()]) :: :ok | {:error, sink_error()}
end

defmodule Vf.Delivery do
  @moduledoc "Sink opening, the flush pass, the background kick and the backlog lines."
  @type sink :: {module(), struct()}     # implementing module and its state, in place of the boxed sink
  @type due :: :now | :background        # Now, Background
  @type mode :: :normal | :retry_now     # Normal, RetryNow
  @type sink_error :: {atom(), term()}   # tagged error; variant names open (Review findings)
  @type delivery_error :: {atom(), term()}

  @spec open(Vf.Config.SinkConfig.t()) :: {:ok, sink()} | {:error, sink_error()}  # "file" and "transporter" (C21) in this build
  @spec flush(Vf.Spool.t(), [sink()], due(), mode()) ::
          {:ok, Vf.Delivery.FlushReport.t()} | {:error, delivery_error()}
  @spec flush_kick(Vf.Config.PathEnv.t(), [Vf.Config.SinkKey.t()]) :: :ok  # detached, never fails the caller
  @spec backlog(Vf.Spool.t(), [Vf.Config.SinkKey.t()], DateTime.t()) :: [String.t()]  # "vf: N events queued for …"
end

defmodule Vf.Delivery.FlushReport do
  @type t :: %__MODULE__{delivered: non_neg_integer(), failed: non_neg_integer(), stopped: boolean()}
  defstruct [:delivered, :failed, :stopped]
end
```

## Design

- `deliveries` rows (the Rust table) are claimed with a lease (`claimed_by`, `lease_until`), so two flushers never send one batch. The lease lives in the sink's JSON document (ADR-E14).
- Send happens outside the claim. Settle (delivered or failed) is a second short write. Its layout is the same JSON document (ADR-E14).
- Failure: exponential backoff; breaker opens for `min(3600, 30 · 2^(failures−5))` seconds (design §11.3). A pass stops at the first failure for that sink.
- Background budget: 30 s, then stop and report `stopped`.
- Prune: delivered rows older than 30 days (`RETENTION_MS`). Undelivered rows are kept. Compaction after a flush bounds the segments (ADR-E03); whether compaction applies this rule is open (Review findings).
- File sink: NDJSON append under a lock file, then `:file.sync/1` (ADR-E02, ADR-E03). Lock timeout returns `{:error, sink_error()}`, never blocks forever.
- `flush_kick` starts `vf flush --background` detached through a `Port` on `/bin/sh` (ADR-E07), with `<state>/flush.lock` so only one background flush runs. The kick is never awaited. Skipped when `VF_NO_FLUSH=1`. The Rust Windows flags (`DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP`) have no Elixir answer (NFR-E9, Review findings).
- `backlog` prints one line per sink whose breaker is open or whose oldest pending row is over 1 h old.
- `otlp` sink kind (ADR-0003, owner 2026-11-27): writes the OTLP/JSON payload of `trace` events (traces, logs, metrics) to a JSON file under the state directory, one OTLP export per line. It makes no network request in MVP. The envelope has no git data (C06 I3), so the file has none either. The ack is the file sync, as for the file sink. Live OTLP/HTTP is post-MVP. Implemented by `Vf.Delivery.OTLPFile`.
- `transporter` sink kind (C21, ADR-0003): writes `waka` events to a file the custom transporter reads. No network in MVP; the child-process adapter that runs the transporter is post-MVP, and when built it spawns through `Vf.Exec` (NFR-E4). In MVP the file has no server, so rows settle when the file is synced, as the file sink does. Once a live transporter exists (post-MVP), per-item acks settle rows: `accepted` or `duplicate` → delivered; `retry` → backoff as usual; `rejected` → dead-lettered (kept, never resent, counted by `vf doctor`). A missing ack is `retry`. Batches are at most 25 items. The `waka` envelope's data already holds the heartbeat (C06 wrote it at record time), so the sink builds each `WakaItem` from the stored payload. Nothing calls the vf_waka builder at flush time. Implemented by `Vf.Delivery.TransporterFile`.

## Invariants

- I1: At-least-once: a row is marked delivered only after `send` returns Ok.
- I2: No delivery error changes any command's exit code (NFR-10). Tested through C14.
- I3: Two concurrent flushers never send the same row at the same time.
- I4: Event `id` is the dedup key; consumers may see duplicates after a crash.
- I5: `flush` never deletes an undelivered row.

## Tests

| ID   | Kind                                     | Case                                             | Assertion                                                                     |
| ---- | ---------------------------------------- | ------------------------------------------------ | ----------------------------------------------------------------------------- |
| D-1  | ExUnit, Vf.TestSupport.TestEnv           | flush 10 pending rows to file sink               | file has 10 lines, rows delivered                                             |
| D-2  | ExUnit, Vf.TestSupport.TestEnv           | sink fails on batch 2                            | rows of batch 2 pending; report `stopped`                                     |
| D-3  | ExUnit, Vf.TestSupport.TestEnv           | two flushers, one lease held                     | second claims nothing for that sink (I3)                                      |
| D-4  | ExUnit, Vf.TestSupport.TestEnv           | crash between send and settle (inject)           | rows redelivered on next flush; duplicate ids allowed (I4)                    |
| D-5  | ExUnit                                   | backoff table for failures 1..12                 | matches formula, capped at 3600 s                                             |
| D-6  | ExUnit, Vf.TestSupport.TestEnv           | breaker open                                     | sink skipped, backlog line printed                                            |
| D-7  | ExUnit, Vf.TestSupport.TestEnv           | prune of rows older than 30 days                 | delivered-old pruned; undelivered-old kept (I5)                               |
| D-8  | ExUnit, Vf.TestSupport.TestEnv           | file sink with another process holding the lock  | timeout error, no raise                                                       |
| D-9  | ExUnit, Vf.TestSupport.TestEnv           | `flush_kick` with `VF_NO_FLUSH=1`                | no process spawned                                                            |
| D-10 | ExUnit, Vf.TestSupport.TestEnv           | `flush_kick` when a flush is running             | exits without second flush                                                    |
| D-11 | ExUnit                                   | `backlog` text for pending 2 h old, breaker open | matches `vf: N events queued for <kind>:<ns>.<name> (failing since HH:MM: …)` |
| D-12 | ExUnit, golden fixture (REQUIREMENTS §4) | file sink line format                            | matches the golden fixture                                                    |
| D-13 | ExUnit, Vf.TestSupport.TestEnv           | `RetryNow` clears breaker                        | sink attempted immediately                                                    |

## Non-functional requirements

- NFR-C05-1: `flush` of 1,000 pending rows to the file sink < 500 ms (design budget, not asserted; ADR-E10).
- NFR-C05-2: `flush_kick` returns to the caller in < 20 ms (it does not wait on the child). Design budget, not asserted (ADR-E10).

## Acceptance

- [ ] D-1..D-13 pass; 100% lines and functions (NFR-E1, ADR-E09).
- [ ] `vf doctor` spool and sink lines (C14) read from this app's functions.
- [ ] Killing the parent `vf` after record but before kick leaves rows pending, and a later flush delivers them.

## Out of scope

HTTP and WakaTime sinks (post-MVP), delivery to vfd (planned P1), any retry policy UI.

## Migration notes

- Names: the Rust `vibe_delivery` crate becomes `vf_delivery` with modules `Vf.Delivery.*`; the flush pass (Rust `vibe_flush`) is part of this app per ARCHITECTURE §2 (ADR-E01, ADR-E12).
- Rust `Sink` -> `Vf.Delivery.Sink` behaviour (ARCHITECTURE §3). The mutable receiver is dropped: the sink is a plain value and the file is opened inside `send` (ADR-E02, ADR-E03).
- Boxed sink -> `{module, state}` tuple, dispatched by module (ARCHITECTURE §3; no ADR-E, dispatch rule).
- `Connection` argument -> `Vf.Spool.t()`; SQL claims, settles and prune -> spool operations (ADR-E03).
- `Due` and `Mode` variants -> atoms `:now`, `:background`, `:normal`, `:retry_now` (no ADR-E; syntax mapping from the migration brief).
- `FlushReport` -> struct with the same fields (no ADR-E; syntax mapping).
- Unit-valued results -> `:ok`; error results -> tagged tuples (no ADR-E; syntax mapping).
- Text lists -> lists of strings; `Timestamp` -> `DateTime.t()` (ADR-E02, time from `DateTime`).
- `File::lock` -> lock file; the mechanism for the sink file is open (ADR-E03 defines a lock file for spool writers only).
- `sync_data` -> `:file.sync/1` (ADR-E02, durability).
- JSON output (NDJSON, OTLP/JSON, transporter file) -> `JSON` module (ADR-E02).
- `flush_kick` spawn -> `Port` on `/bin/sh`, detached, not awaited (ADR-E07). Windows detach not carried (ADR-E07, NFR-E9).
- `<state>/flush.lock` is held by the background flush, as in the Rust build (ADR-E07).
- "crate timing gate" -> app timing gate; no per-test timer (ADR-E10).
- Test kinds: `integration` rows use `Vf.TestSupport.TestEnv` (NFR-E3); no row in this spec needs git, so none uses real git (no ADR-E; kind mapping from the migration brief). `unit` -> ExUnit.
- Snapshot D-12 -> golden fixture (REQUIREMENTS §4; no ADR-E, kind mapping).
- Coverage: 100% lines and functions, no region metric (ADR-E09, NFR-E1).

## Review findings

- Delivery state has no Elixir layout. The `deliveries` lease (`claimed_by`, `lease_until`), the settle write and the 30-day prune are SQL-era designs. ADR-E03 covers event segments only and forbids SQL queries; ARCHITECTURE §7 names `<state>/sink-state/` for breaker and backlog state but gives no lease or settle format. I1, I3 and I5 depend on it. Resolved (owner, 2026-11-30, ADR-E14): one JSON document per sink in `<state>/sink-state/`, holding the lease and settle state.
- Spool API for the flush is unassigned. `flush` and `backlog` take the spool, but ARCHITECTURE §2 gives vf_spool only open, record and the migration gate. Read, claim, settle and compaction need an owner in vf_spool.
- File-sink lock: `File::lock` (advisory lock on the output file) has no OTP stdlib equivalent (ADR-E02). ADR-E03 defines a lock file for spool writers only. The mechanism is open (Rust behaviour with no Elixir answer).
- Dependency edges differ. ARCHITECTURE §1 gives vf_delivery -> vf_telemetry, vf_waka and vf_spool. The handover `vf_delivery.md` lists config, record (vf_spool), schema, transport (vf_waka) and waka. Telemetry appears only in ARCHITECTURE; config and schema appear only in the handover. The otlp sink writes a payload C06 already built, so no call into vf_telemetry is specified here. Architect to reconcile §1.
- The generic `file` sink kind (D-1, D-8, D-12; the `open` comment) has no module. ARCHITECTURE §3 lists only `Vf.Delivery.OTLPFile` and `Vf.Delivery.TransporterFile`. The `open` comment also omits the `otlp` kind that the Design describes. Owner decision: a third module, or the shared NDJSON writer of the two file sinks.
- C21 `Transporter`: ARCHITECTURE §3 does not list it, while the handover `vf_transport.md` marks it as a behaviour and ARCHITECTURE §2 places the contract in vf_waka. The §3 rule needs a second planned implementation; C21 plans the child-process adapter. Owner or architect decision.
- Per-operation budgets NFR-C05-1 (500 ms) and NFR-C05-2 (20 ms) need a per-call timer, and ADR-E10 has none. Resolved (owner, 2026-11-30): design budgets, not asserted.
- Windows detach (`DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP`) has no Elixir answer; ADR-E07 and NFR-E9 leave Windows untested. Recorded as Rust behaviour with no Elixir answer.
- Types owned elsewhere: `SinkKey`, `SinkConfig`, `PathEnv` (C03) and `Envelope` (C01) have no module names in ARCHITECTURE §2; the `Vf.Config.*` names here are proposed. SinkError and DeliveryError variants are not listed in C05, so their tags are open.
- Handover drift: the handover used is `vf_delivery.md`, which lists `exqlite (bundled)` (conflicts with ADR-E02 and ADR-E03) and requires line coverage only (NFR-E1 also requires functions). `vf_flush.md`, which covers the flush pass in this app, requires region coverage, which ADR-E09 excludes.
