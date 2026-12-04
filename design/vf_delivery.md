# vf_delivery: design

Status: the spec records the delivery queue as complete, and the file sink, the flush pass, `vf flush`, the background kick and the backlog lines as built. The HTTP and WakaTime sinks are not built; both are post-MVP. The C05 spec is the source of the Design section.

## C05 spec: vf_delivery

### Purpose

Move spooled events to sinks, at-least-once, without ever affecting a command's exit code. It owns the delivery queue (leases, backoff, breaker), the file sink, the flush pass, the background kick, and the backlog and doctor lines. Not for: recording events (vf_pipeline), sink config loading (vf_config §4).

### Depends on and used by

Depends on: C01 (vf_schema: the envelope), vf_config §4 (`sinks`, `keys_in`), C04 (vf_spool: `open_spool`), C20 (vf_waka: `WakaItem` type), vf_waka.md (the transporter contract).

Used by: vf_pipeline (kick after record), C14 (vf_cli: `vf flush`, `vf doctor`).

### Public API (frozen)

```elixir
defmodule Vf.Delivery.Sink do
  @moduledoc "Behaviour for the delivery sink. Implementations: Vf.Delivery.OTLPFile, Vf.Delivery.TransporterFile, test FakeSink."
  @callback kind(sink :: struct()) :: String.t()
  @callback key(sink :: struct()) :: Vf.Config.SinkKey.t()
  @callback send(sink :: struct(), batch :: [Vf.Schema.Envelope.t()]) :: :ok | {:error, sink_error()}
end

defmodule Vf.Delivery do
  @moduledoc "Sink opening, the flush pass, the background kick and the backlog lines."
  @type sink :: {module(), struct()}     # implementing module and its state
  @type due :: :now | :background
  @type mode :: :normal | :retry_now
  @type sink_error :: {atom(), term()}   # tagged error; variant names are open (see Gaps)
  @type delivery_error :: {atom(), term()}

  @spec open(Vf.Config.SinkConfig.t()) :: {:ok, sink()} | {:error, sink_error()}  # "otlp" and "transporter" kinds in this build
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

### Design

- This app holds the flush pass, the sinks and the background kick. Its modules are under `Vf.Delivery`.
- Each sink has one JSON document in `<state>/sink-state/`. It holds the lease and the settle state. A pass claims pending rows under a lease (`claimed_by`, `lease_until`), so two flushers never send one batch.
- Send happens outside the claim. Settling (marking rows delivered or failed) is a second short write to the same document.
- Failure: exponential backoff. The breaker opens for `min(3600, 30 · 2^(failures−5))` seconds. A pass stops at the first failure for that sink.
- Background budget: 30 s, then stop and report `stopped`.
- Prune: delivered rows older than 30 days are removed. Undelivered rows are kept. Compaction after a flush bounds the event segments. Whether compaction applies the 30-day rule is open (see Gaps).
- The flush takes the spool (`Vf.Spool.t()`). Claims, settles and prune are spool operations.
- A sink is a plain value, held as a `{module, state}` tuple. Calls dispatch on the module. The file of a file sink is opened inside `send`.
- File sink: NDJSON append under a lock file, then `:file.sync/1` (ADR-E02). A lock timeout returns `{:error, sink_error()}`; it never blocks forever. The lock mechanism for the sink file is open (see Gaps).
- JSON output (NDJSON, OTLP/JSON and the transporter file) uses the stdlib `JSON` module (ADR-E02).
- `flush_kick` starts `vf flush --background` detached through a `Port` on `sh`. The kick is never awaited, and it is skipped when `VF_NO_FLUSH=1`. The background flush holds `<state>/flush.lock`, so only one runs. The Windows detach flags (`DETACHED_PROCESS`, `CREATE_NEW_PROCESS_GROUP`) have no Elixir answer (see Gaps).
- `backlog` prints one line per sink whose breaker is open or whose oldest pending row is over 1 h old.
- `otlp` sink kind (owner, 2026-11-27): writes the OTLP/JSON payload of `trace` events (traces, logs, metrics) to a JSON file under the state directory, one OTLP export per line. It makes no network request in MVP. The envelope has no git data (vf_pipeline I3), so the file has none either. The ack is the file sync, as for the file sink. Live OTLP/HTTP is post-MVP. Implemented by `Vf.Delivery.OTLPFile`.
- `transporter` sink kind (the transporter contract is in vf_waka.md): writes `waka` events to a file that the custom transporter reads. There is no network in MVP. The child-process adapter that runs the transporter is post-MVP; when it is built, it spawns through `Vf.Exec`. In MVP the file has no server, so rows settle when the file is synced, as the file sink does. Once a live transporter exists (post-MVP), per-item acks settle rows: `accepted` or `duplicate` → delivered; `retry` → backoff as usual; `rejected` → dead-lettered (kept, never resent, counted by `vf doctor`). A missing ack is `retry`. Batches are at most 25 items. The `waka` envelope's data already holds the heartbeat (vf_pipeline wrote it at record time), so the sink builds each `WakaItem` from the stored payload. Nothing calls the vf_waka builder at flush time. Implemented by `Vf.Delivery.TransporterFile`.

### Invariants

- I1: At-least-once: a row is marked delivered only after `send` returns `:ok`.
- I2: No delivery error changes any command's exit code. Tested through C14 (vf_cli).
- I3: Two concurrent flushers never send the same row at the same time.
- I4: Event `id` is the dedup key; consumers may see duplicates after a crash.
- I5: `flush` never deletes an undelivered row.

### Tests

The rows marked hermetic test environment need that environment, which is not built (ARCHITECTURE.md §9). No row in this spec needs git, so none uses real git.

| ID   | Kind                                                          | Case                                             | Assertion                                                                     |
| ---- | ------------------------------------------------------------- | ------------------------------------------------ | ----------------------------------------------------------------------------- |
| D-1  | ExUnit, hermetic test environment                             | flush 10 pending rows to file sink               | file has 10 lines, rows delivered                                             |
| D-2  | ExUnit, hermetic test environment                             | sink fails on batch 2                            | rows of batch 2 pending; report `stopped`                                     |
| D-3  | ExUnit, hermetic test environment                             | two flushers, one lease held                     | second claims nothing for that sink (I3)                                      |
| D-4  | ExUnit, hermetic test environment                             | crash between send and settle (inject)           | rows redelivered on next flush; duplicate ids allowed (I4)                    |
| D-5  | ExUnit                                                        | backoff table for failures 1..12                 | matches formula, capped at 3600 s                                             |
| D-6  | ExUnit, hermetic test environment                             | breaker open                                     | sink skipped, backlog line printed                                            |
| D-7  | ExUnit, hermetic test environment                             | prune of rows older than 30 days                 | delivered-old pruned; undelivered-old kept (I5)                               |
| D-8  | ExUnit, hermetic test environment                             | file sink with another process holding the lock  | timeout error, no raise                                                       |
| D-9  | ExUnit, hermetic test environment                             | `flush_kick` with `VF_NO_FLUSH=1`                | no process spawned                                                            |
| D-10 | ExUnit, hermetic test environment                             | `flush_kick` when a flush is running             | exits without second flush                                                    |
| D-11 | ExUnit                                                        | `backlog` text for pending 2 h old, breaker open | matches `vf: N events queued for <kind>:<ns>.<name> (failing since HH:MM: …)` |
| D-12 | ExUnit, golden fixture kept in the app's test/fixtures folder | file sink line format                            | matches the golden fixture                                                    |
| D-13 | ExUnit, hermetic test environment                             | `RetryNow` clears breaker                        | sink attempted immediately                                                    |

### Non-functional requirements

- NFR-C05-1: `flush` of 1,000 pending rows to the file sink < 500 ms (design budget, not asserted).
- NFR-C05-2: `flush_kick` returns to the caller in < 20 ms (it does not wait on the child). Design budget, not asserted.

### Acceptance

- [ ] D-1..D-13 pass; the app meets its coverage threshold, which is set per project (vf_config D18; ADR-E09).
- [ ] `vf doctor` spool and sink lines (C14, vf_cli) read from this app's functions.
- [ ] Killing the parent `vf` after record but before kick leaves rows pending, and a later flush delivers them.

### Out of scope

HTTP and WakaTime sinks (post-MVP), delivery to the delivery daemon (planned, not built), any retry policy UI.

### Gaps

Owned gap items, in plain words:

- the file sink
- the flush pass
- the `vf flush` command (library half)
- the background kick
- the backlog lines
- the delivery data for `vf doctor` (data half)
- the delivery queue

Open issues:

- The Windows detach flags have no Elixir answer, and Windows is not tested.
- The lock mechanism for the sink file is not settled. An advisory file lock has no OTP stdlib equivalent, and the lock file defined for spool writers does not cover the sink file.
- The generic `file` sink kind, used by D-1, D-8 and D-12, has no module. The owner must choose between a third module and a shared NDJSON writer for the two file sinks.
- The spool operations that the flush needs (read, claim, settle and compaction) have no owner in vf_spool yet.
- The 30-day prune has no Elixir layout. The layout of the sink document covers the lease and the settle state only.
- Whether compaction applies the 30-day prune rule is open.
- `Vf.Config.SinkKey`, `Vf.Config.SinkConfig` and `Vf.Config.PathEnv` are proposed names in the Public API above. vf_config D19 makes the sink key a plain string.
- The error variants of `sink_error()` and `delivery_error()` are not listed, so their tags are open.
