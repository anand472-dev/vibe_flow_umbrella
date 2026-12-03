# C21 vf_transport (handover behaviour)

Migrated from C21-vibe_transport.md (Rust build). Elixir app(s): vf_waka.

Rust crate `vibe_transport` maps to the behaviour `Vf.Transport` in vf_waka (ARCHITECTURE §2 folds it into that app; see Review findings). Status: proposed.

## Purpose

The handover boundary. vf generates payloads (C20) and hands them to a custom transporter. The transporter owns HTTP, auth, retries, the server protocol, and the plugin heartbeats. This module defines the contract and one adapter that runs the transporter as a child process. Nothing else in vf knows how the server is reached.

## Status

Proposed. MVP: no live sink. The contract below is the file it writes; the child-process adapter is post-MVP. Replaces the Rust build's `wakatime-cli` exporter (SK2) and its HTTP sink (SK1, `vibe_track`) as vf-side work. The server is the user's custom transporter, which is out of this repository.
Elixir: `Vf.Transport.Exec` is the planned live path. ARCHITECTURE §2 and ADR-E11 make it a stub that exits 2 "not available in this build". Its rows below are kept; see Review findings.

## Gaps owned

New: T-TRAIT (`Vf.Transport` behaviour), T-EXEC (child-process adapter), T-ACK (ack handling), T-FAKE (test transporter).

## Depends on / Used by

Depends on: C20 (`Vf.Waka.Item`, same app), C01 (event id, `vf_schema`).
Used by: C05 (the `transporter` sink kind, `Vf.Delivery.TransporterFile`, adapts this behaviour to the delivery queue), C14 (`vf doctor` checks the command).

## Public API (frozen)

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

defmodule Vf.Transport.Exec do                    # the only adapter in this build; planned live path (stub, see Status)
  @behaviour Vf.Transport
  defstruct [:command, :timeout]                  # command: argv list; timeout in milliseconds
  @spec new([String.t()], non_neg_integer()) :: {:ok, t()} | {:error, {:failed, String.t()}}
end

# Vf.TestSupport.FakeTransporter: test-only; scripted acks per call (the script is held in an Agent)
```

## Handover contract (the stable part, documented for the custom transporter)

vf runs the configured command once per batch with these rules:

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
- `retry`: the row stays pending with backoff (C05).
- `rejected`: the row is dead-lettered (kept, never sent again) and `vf doctor` reports the count.

The transporter is expected to dedupe on `id` (`duplicate` is the answer for a repeated id).

## Design

- The adapter starts the command through `Vf.Exec` (the only spawn site, NFR-E4), as an argv list and never through a shell, with the batch on stdin. No secrets in the argv; the transporter reads its own credentials from its own config.
- The child's environment is cleared, then set to exactly: `PATH` (copied from the parent), `VF_MACHINE`, `VF_VERSION`, `VF_TRANSPORT_BATCH` (count). Nothing else from the caller's `VF_*` or `*_TOKEN` variables reaches the child.
- The command is resolved to an absolute path on `PATH` in `Vf.Transport.Exec.new/2` (`System.find_executable/1`). A command that does not resolve fails there with `{:error, {:failed, "command not found: <name>"}}`, so doctor (DR-8) and the flush agree on the same binary.
- `machine` in the stdin contract is the machine id from vf_schema (C01): a salted hash of the hostname, never the hostname.
- Timeout default 30 s (30 000 ms). Killing the child on timeout is mandatory.
- Batches never exceed 25 items (the value from C20 `batches/2`).
- vf never reads editor plugin traffic. Plugins talk to the transporter. vf does not need to know the plugin exists.

## Invariants

- I1: An item is marked done only after an `accepted` or `duplicate` ack for that id.
- I2: A missing ack is `retry`, never done.
- I3: Batch size ≤ 25.
- I4: The command is never run through a shell.
- I5: Tokens and `*_TOKEN` variables never reach the child's environment.

## Tests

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

## Non-functional requirements

- NFR-C21-1: Spawn plus one batch of 25 items round-trip < 100 ms against a local echo command (design budget, not asserted; ADR-E10). Owner ruling (2026-11-28): this figure is now a design budget, not asserted (owner, 2026-11-30, superseding this ruling for this build), not an assertion in any test (ADR-E10).
- NFR-C21-2: The adapter has no HTTP module or Hex package. All network code lives in the transporter.

## Acceptance

- [ ] T-1..T-14 pass; 100% line and function coverage (`mix test --cover`, NFR-E1).
- [x] A reference echo transporter (shipped as a test fixture, not product code) passes the contract end to end with C20 payloads. WAIVED (owner, 2026-11-28): the tests drive the C20 types through the adapter end to end, but heartbeats are not enabled through `Vf.Waka.from_envelope/2`, because that needs vf_config, which this module's Rust crate may not depend on (see Review findings).
- [ ] The contract section above is copied verbatim into the transporter's own documentation (single source: this spec).

## Out of scope

The server, its database, HTTP, auth, the Wakapi/WakaTime API surface, plugin heartbeats, retries beyond the ack rules, and any second transporter kind.

## Migration notes

- Rust crate `vibe_transport` → behaviour `Vf.Transport` in vf_waka (ADR-E01, ADR-E12).
- The Rust transporter interface → `@behaviour Vf.Transport`. Its `Send` bound is dropped (ADR-E02: no shared-memory threading).
- `&mut self` → the transporter value is passed in. `Vf.Transport.Exec` holds no state. The test fake's per-call script is held in an Agent (ADR-E02, standard library).
- Rust Result and the `TransportError` enum → tagged tuples; `Duration` → milliseconds (ADR-E02).
- `Ack` and `AckStatus` → struct `%Vf.Transport.Ack{}` and atoms (ADR-E12).
- `ExecTransporter` → `Vf.Transport.Exec`. The PATH lookup → `System.find_executable/1` (ADR-E02).
- The child spawn and timeout kill → `Vf.Exec` (NFR-E4; ADR-E02).
- NDJSON handling → the `JSON` module (ADR-E02).
- The Rust `xtask` timing gate → `mix vf.timing` (ADR-E10).
- The Rust `FakeTransporter` → `Vf.TestSupport.FakeTransporter`, test-only (ADR-E01).
- Test kinds: integration → ExUnit with a real OS process; prop → StreamData (ADR-E09). The Rust test runner → `mix test --cover` (ADR-E09).
- "No HTTP dependency" → no HTTP module and no runtime Hex package (NFR-E12).

## Review findings

- Behaviour kind: the handover (`vf_transport.md`, wave 3) says behaviour, and the migration brief asks for a `Vf.Transport`-style behaviour. ARCHITECTURE §3 has no Transporter row. The migration rule would make an unlisted Rust interface a plain module. Kept as `@behaviour Vf.Transport` because it has two implementations (`Exec` and the fake), which §3's own rule allows. The architect should add the row or confirm a plain module.
- App: the handover makes transport a separate app with its own wave and dependency list. ARCHITECTURE §2 folds it into vf_waka, so the dependency on the waka app becomes internal. The handover needs merging.
- Status conflict: this spec says the child-process adapter is post-MVP. ARCHITECTURE §2 and ADR-E11 make the WakaTime live path a stub that exits 2. The handover's Done-when still requires the test table, and this spec keeps T-1..T-14. Owner decision: is `Vf.Transport.Exec` a stub in this build, and do T-1..T-14 run?
- Dependency edges: `Vf.Transport.Exec` spawns through `Vf.Exec`, which lives in vf_git. ARCHITECTURE §1 has no vf_waka → vf_git edge, and ARCHITECTURE §2 gives vf_waka "none" as its runtime processes, although spawned children are Exec tasks.
- Waiver (2026-11-28, reference echo transporter): its stated reason is that this crate may not depend on the config app. In the Elixir build transport sits in vf_waka, which depends on vf_config (C20), so the stated reason no longer holds. Owner to decide whether the waiver stands.
- `Vf.TestSupport.FakeTransporter` is test-only, but ARCHITECTURE §2's vf_testsupport row does not list it. Architect to confirm the placement.
- Owner decision (2026-12-03): T-13 and T-14 are acceptance tests, as the Acceptance section already states (T-1..T-14).
- Machine id: ADR-E04 says machine ids take the `sha256:` prefix, and the Rust `m:` prefix is replaced by `sha256:` (owner, 2026-11-30). The `machine` field carries the value vf_schema emits.
- The handover Done-when asks for 100% line coverage; NFR-E1 and ADR-E09 require lines and functions. This spec states lines and functions.
