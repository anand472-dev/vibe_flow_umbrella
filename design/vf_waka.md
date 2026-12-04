# vf_waka: design

Status: proposed, as the C21 spec states it. In this build there is no live sink. The `transporter` sink in C05 (vf_delivery) writes the protocol's NDJSON lines to a file instead. The child-process adapter `Vf.Transport.Exec` is a stub: it refuses every batch as not available and starts nothing (ADR-E11; vf_interface §10.4 and §17). The heartbeat builder (C20 (vf_waka)) is not built in this build. The external transporter program is outside this repository. The Design sections below are taken from the C21 spec, which is their source.

## C21 spec: vf_waka

Module: `Vf.Transport`, a behaviour defined in [vf_interface](vf_interface.md) §10. The live adapter `Vf.Transport.Exec` is in vf_waka. The behaviour is a behaviour rather than a plain module because it has two implementations: the live adapter and the test fake.

### Purpose

The boundary between vf and the transporter. vf generates payloads (C20 (vf_waka)) and hands them to the external transporter program. The transporter program owns HTTP, auth, retries, the server protocol, and the plugin heartbeats. This module defines the contract and one adapter that runs the transporter as a child process. Nothing else in vf knows how the server is reached.

### Depends on and used by

Depends on: C20 (vf_waka) for the item type (`Vf.Waka.Item`, same app); C01 (vf_schema) for the event id and the machine id.

Used by: the `transporter` sink kind in C05 (vf_delivery), `Vf.Delivery.TransporterFile`. In this build it writes the file the transporter reads; once the live adapter is built, it adapts this behaviour to the delivery queue. Also C14 (vf_cli): `vf doctor` checks the command.

### Public API

```elixir
defmodule Vf.Transport do
  @type transport_error ::
          {:unavailable, retry_after_ms :: non_neg_integer() | nil}
          | {:failed, String.t()}
          | :timeout

  # Takes at most 25 items (the WakaTime bulk limit). Returns one ack per item it handled.
  @callback name(transporter :: term()) :: String.t()
  @callback send(transporter :: term(), [Vf.Waka.Item.t()]) ::
              {:ok, [Vf.Transport.Ack.t()]} | {:error, transport_error()}
end

%Vf.Transport.Ack{id: String.t(), status: :accepted | :duplicate | :retry | :rejected, reason: String.t() | nil}

defmodule Vf.Transport.Exec do                    # the only adapter in this build; a stub (see Status)
  @behaviour Vf.Transport
  defstruct [:command, :timeout]                  # command: argv list; timeout in milliseconds
  @spec new([String.t()], non_neg_integer()) :: {:ok, t()} | {:error, {:failed, String.t()}}
end

# Vf.TestMock.FakeTransporter (vf_test_mock): test-only; the term it is built with says how it answers, and no process is started
```

Stubs refuse calls with `{:error, {:not_available, message}}`. The `{:not_available, message}` variant of `transport_error()` is added by [vf_interface](vf_interface.md) §17. In this build `Vf.Transport.Exec` has `name/1` and `send/2` only; `new/2` is the planned constructor.

### Transporter protocol

vf runs the configured command once per batch with these rules. The transporter program follows them; this section is the stable part of the contract.

| Channel        | Format                                                                                                                                            |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| stdin          | NDJSON, one line per item: `{"id": "<event id>", "seq": <n>, "machine": "...", "actor": {...}, "heartbeat": <WakaTime body with "vf" extension>}` |
| stdout         | NDJSON acks, one line per handled item: `{"id": "<event id>", "status": "accepted" \| "duplicate" \| "retry" \| "rejected", "reason": "..."}`     |
| stderr         | free text, captured to the delivery log, never parsed                                                                                             |
| exit 0         | every item has an ack line (missing acks are treated as `retry`)                                                                                  |
| exit 75        | transporter unavailable; all items `retry`; `Retry-After` may appear as a stderr hint only                                                        |
| any other exit | the whole batch is `retry`; the reason is the stderr tail                                                                                         |
| timeout        | the child is killed; the batch is `retry`                                                                                                         |

Ack meanings for vf:

- `accepted` and `duplicate`: the row is delivered (done).
- `retry`: the row stays pending with backoff, as C05 (vf_delivery) defines.
- `rejected`: the row is dead-lettered (kept, never sent again) and `vf doctor` reports the count.

The transporter is expected to dedupe on `id` (`duplicate` is the answer for a repeated id).

### Design

- The adapter starts the command through `Vf.Exec` (the only spawn site in the build), as an argv list and never through a shell, with the batch on stdin. No secrets in the argv; the transporter reads its own credentials from its own config.
- The child's environment is cleared, then set to exactly: `PATH` (copied from the parent), `VF_MACHINE`, `VF_VERSION`, `VF_TRANSPORT_BATCH` (count). Nothing else from the caller's `VF_*` or `*_TOKEN` variables reaches the child.
- The command is resolved to an absolute path on `PATH` in `Vf.Transport.Exec.new/2` (`System.find_executable/1`). A command that does not resolve fails there with `{:error, {:failed, "command not found: <name>"}}`, so the `vf doctor` check and the flush use the same binary.
- `machine` in the stdin contract is the machine id that vf_schema (C01 (vf_schema)) emits: a salted hash of the hostname, never the hostname.
- Timeout default 30 s (30 000 ms). Killing the child on timeout is mandatory.
- Batches never exceed 25 items (the value that C20 (vf_waka) batching uses).
- The adapter holds no state. NDJSON is encoded and decoded with the standard `JSON` module.
- vf never reads editor plugin traffic. Plugins talk to the transporter. vf does not need to know the plugin exists.

### Invariants

- I1: An item is marked done only after an `accepted` or `duplicate` ack for that id.
- I2: A missing ack is `retry`, never done.
- I3: Batch size ≤ 25.
- I4: The command is never run through a shell.
- I5: Tokens and `*_TOKEN` variables never reach the child's environment.

### Tests

| ID   | Kind                                | Case                                              | Assertion                                                        |
| ---- | ----------------------------------- | ------------------------------------------------- | ---------------------------------------------------------------- |
| T-1  | ExUnit, real OS process (`Vf.Exec`) | fake command echoes accepted acks for each id     | all items done                                                   |
| T-2  | ExUnit, real OS process             | fake command omits one ack                        | that item `retry` (I2)                                           |
| T-3  | ExUnit, real OS process             | fake command exits 75                             | all items `retry`, no ack parse                                  |
| T-4  | ExUnit, real OS process             | fake command exits 1 with stderr                  | batch `retry`, stderr tail kept                                  |
| T-5  | ExUnit, real OS process             | fake command sleeps past timeout                  | killed, batch `retry` (timeout)                                  |
| T-6  | ExUnit, real OS process             | ack `rejected`                                    | row dead-lettered, not retried                                   |
| T-7  | ExUnit, real OS process             | ack `duplicate`                                   | treated as done                                                  |
| T-8  | ExUnit                              | batch of 26 items                                 | rejected before spawn (I3)                                       |
| T-9  | ExUnit                              | command given as a string with `;`                | not run through a shell; argv kept verbatim (I4)                 |
| T-10 | ExUnit, real OS process             | `GITHUB_TOKEN` and `VF_FORGE_TOKEN` set in parent | absent from child env (I5)                                       |
| T-11 | ExUnit                              | ack for an unknown id                             | ignored, no crash                                                |
| T-12 | property (StreamData, ADR-E09)      | any ack sequence                                  | done only for `accepted`/`duplicate` (I1)                        |
| T-13 | ExUnit                              | command name not on `PATH`                        | `new/2` fails with "command not found"; nothing spawned          |
| T-14 | ExUnit, real OS process             | child env inspected                               | exactly `PATH`, `VF_MACHINE`, `VF_VERSION`, `VF_TRANSPORT_BATCH` |

T-1 to T-14 describe the adapter for when it is built (see Gaps). StreamData, used by T-12, is test-only and optional (ADR-E09).

### Non-functional requirements

- NFR-C21-1: Spawn plus one batch of 25 items round-trip < 100 ms against a local echo command. This is a design budget, not asserted by any test in this build (owner, 2026-11-30).
- NFR-C21-2: The adapter has no HTTP module or Hex package. All network code lives in the transporter.

### Acceptance

- [ ] T-1..T-14 pass, and the app meets its coverage threshold for lines and functions (`mix test --cover`). The threshold is set per project ([vf_config](vf_config.md) D18; [ADR-E09 amendment](DECISIONS.md)).
- [x] A reference echo transporter (a test fixture, not product code) passes the contract end to end with C20 payloads. Waived by the owner on 2026-11-28 for heartbeats; see Gaps.
- [ ] The transporter protocol section is copied verbatim into the transporter program's own documentation; this file is the single source.

### Out of scope

The server, its database, HTTP, auth, the WakaTime API surface, plugin heartbeats, retries beyond the ack rules, and any second transporter kind.

### Gaps

- Owned by this spec (new): the behaviour contract, the child-process adapter, ack handling, and the test transporter.
- The live adapter is a stub in this build (ADR-E11). T-1 to T-14 describe it for when it is built, and they do not run in this build.
- No reference echo transporter is in this build's tests, so the acceptance item above is not backed by a fixture here.
- The end-to-end check does not enable heartbeats through `Vf.Waka.from_envelope/2`, the builder of C20 (vf_waka), which is not built in this build. The owner waived this on 2026-11-28 and has not decided whether the waiver stands.
- When the live adapter is built, it runs through `Vf.Exec` in vf_git. vf_waka does not yet declare that dependency.

### Decisions

- Owner decision (2026-12-03): T-13 and T-14 are acceptance tests, as the Acceptance section states for T-1..T-14.
- Machine ids take the `sha256:` prefix (owner, 2026-11-30). The `machine` field carries the value that vf_schema emits.
