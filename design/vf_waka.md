# vf_waka

Status: not built. The one module is a stub that refuses every call. Checked against `apps/vf_waka` on 2026-12-04.

## 1. Purpose

`vf_waka` is meant to be the boundary between vf and an external transporter program that sends waka heartbeats. vf generates the payloads and hands them to the transporter, which owns HTTP, auth, retries, the server protocol and plugin heartbeats. The `Vf.Transport` behaviour that the adapter implements is defined in `vf_interface` (`apps/vf_interface/lib/vf/transport.ex`). It is a behaviour because it has two implementations: this app's adapter and `Vf.TestMock.FakeTransporter` in `vf_test_mock`.

In this build the app holds one module, `Vf.Transport.Exec`, which refuses every batch as not available and starts no process (ADR-E11). The live adapter, the heartbeat builder and the protocol are planned (§9). The transporter file sink in `vf_delivery` takes the place of the adapter: it writes the lines that the transporter reads. The app does not own HTTP, the WakaTime API, plugin heartbeats, the server or its database, or retries beyond the ack rules.

## 2. Public interface

| Entry point                | Kind     | Arguments and result                                                                                                             | Exit code or error               |
| -------------------------- | -------- | -------------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| `Vf.Transport.Exec.send/2` | callback | `(transporter, items)`. Returns `{:error, {:not_available, "the live transporter is not built in this build"}}` for every batch. | `{:not_available, message}` (§5) |
| `Vf.Transport.Exec.name/1` | callback | `(transporter)`. Returns `"exec"`.                                                                                               | None                             |

The callbacks are those of `Vf.Transport`, which `vf_interface` defines. The `{:not_available, message}` variant of its error type is in the same file. No command is added to `vf`.

## 3. Behaviour

| Rule | Statement                                                                                                                                                                        | Enforced in                         | Tested in                                                                             |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------- | ------------------------------------------------------------------------------------- |
| R1   | `send/2` refuses every batch, whatever its items, with `{:error, {:not_available, "the live transporter is not built in this build"}}`. It starts no process and returns no ack. | `lib/vf/transport/exec.ex` `send/2` | `test/vf/transport/exec_test.exs` "IF-6: send refuses every batch with not_available" |
| R2   | `name/1` returns `"exec"` for any transporter term.                                                                                                                              | `lib/vf/transport/exec.ex` `name/1` | `test/vf/transport/exec_test.exs` "the adapter names itself"                          |
| R3   | `Vf.Transport.Exec` declares `@behaviour Vf.Transport`.                                                                                                                          | `lib/vf/transport/exec.ex`, line 8  | `test/vf/transport/exec_test.exs` "the adapter implements the transporter behaviour"  |

## 4. State and files

None. `Vf.Transport.Exec` writes no file, starts no process and keeps no state (`lib/vf/transport/exec.ex`). The transporter file that carries the protocol's stdin lines is written by `Vf.Delivery.TransporterFile` in `vf_delivery`, under `<state>/sinks/` (`design/ARCHITECTURE.md` §7.1).

## 5. Errors

| Shape                       | When                       | Text the user sees                                                                                                                                                                                                        |
| --------------------------- | -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `{:not_available, message}` | R1: every call of `send/2` | No command calls `send/2` in this build. `vf doctor` prints `transporter sink KEY: the live transporter is not built in this build` as a WARN for each transporter sink (`apps/vf_cli/lib/vf/cli/doctor/delivery.ex:42`). |

This app sets no exit code. ADR-E11 says the stubs exit 2 with "not available", but no code path reaches the adapter.

## 6. Dependencies

- **Depends on:** `vf_interface`, for the `Vf.Transport` behaviour (`mix.exs`; `lib/vf/transport/exec.ex` line 8).
- **Used by:** none. `vf_delivery` writes the transporter file itself and does not list this app (`apps/vf_delivery/lib/vf/delivery/transporter_file.ex` has no reference to it). `vf_cli`'s doctor checks the transporter program on `PATH` itself (`apps/vf_cli/lib/vf/cli/doctor/delivery.ex:34-42`).

Checked against every `apps/*/mix.exs`. No app lists `vf_waka`.

## 7. Decisions

- ADR-E11: the live transporter is a stub, and it refuses calls as not available (note of 2026-12-02).
- ADR-E17: the planned live adapter runs the transporter through `Vf.Exec`, the only spawn site. Not built (§9).
- ADR-E02: the planned protocol uses the stdlib `JSON` module, and the adapter has no HTTP module or Hex package. Both hold in this build.

## 8. Tests

- Run: `cd apps/vf_waka && MIX_ENV=test mix coveralls` (the gate is 100%; `coveralls.json` skips `test/support/`, which the app does not have).
- `test/test_helper.exs`: `ExUnit.start()` only.
- `test/vf/transport/exec_test.exs` (async): the refusal, the name and the behaviour (R1 to R3).
- No fixtures. The planned suite T-1 to T-14 is not written (§9).
- Not covered: every planned behaviour in §9. The app's coverage is the one module, `Vf.Transport.Exec`.

## 9. Not built and known gaps

Planned behaviour. Each item is kept, and none is built.

- Live adapter: `Vf.Transport.Exec.new/2` and `defstruct [:command, :timeout]`; the child process started through `Vf.Exec` with an argv list and no shell; the child environment cleared and set to exactly `PATH`, `VF_MACHINE`, `VF_VERSION` and `VF_TRANSPORT_BATCH`; the command resolved on `PATH` in `new/2`; a 30 000 ms timeout that kills the child (`lib/vf/transport/exec.ex`, 18 lines).
- Stdin protocol: one NDJSON line per item with `id`, `seq`, `machine`, `actor` and `heartbeat`. The file sink writes these lines (`apps/vf_delivery/lib/vf/delivery/transporter_file.ex:29-32`), but no code runs a transporter.
- Stdout protocol: one ack line per item, with status `accepted`, `duplicate`, `retry` or `rejected`. Exit 0 needs an ack for every item, and a missing ack is `retry`. Exit 75 is unavailable and retries the batch. Any other exit retries the batch, with the stderr tail. A timeout kills the child and retries. Nothing reads acks.
- Ack meanings in the delivery queue: `accepted` and `duplicate` are done, `retry` stays pending, and `rejected` is dead-lettered and counted by `vf doctor`. Not built.
- Item type: `Vf.Transport.send/2` takes `[map()]` (`apps/vf_interface/lib/vf/transport.ex:19`). The planned item type `Vf.Waka.Item` does not exist.
- Stdin `id`: the planned contract gives the event id. The file sink writes `<event id>:0` (`apps/vf_delivery/lib/vf/delivery/transporter_file.ex:34-38`). The contract for `id` is open.
- Heartbeat builder (C20), `Vf.Waka`, is not built. `vf_pipeline` takes a builder function, and its default is no heartbeats (`apps/vf_pipeline/lib/vf/pipeline.ex:28, 89`). `Vf.Waka.Ext` does not exist, although `apps/vf_schema/lib/vf/schema/kinds.ex:11-12` says it lives in this app.
- Dependencies: `mix.exs` lists `vf_interface` only. `design/ARCHITECTURE.md` §1 (line 42) gives `vf_config` and `vf_schema`, and the live adapter needs `vf_git` for `Vf.Exec`. None of them is declared.
- The stdin `machine` field carries the `sha256:` id that `Vf.Schema.machine_id/2` returns (`apps/vf_schema/lib/vf/schema.ex:114-115`; owner decision of 2026-11-30). That field is built in `vf_schema`, and nothing here sends it.
- Invariants of the adapter: I1, an item is done only after an `accepted` or `duplicate` ack for its id; I2, a missing ack is `retry`; I3, a batch has at most 25 items; I4, the command is never run through a shell; I5, tokens and `*_TOKEN` variables never reach the child. None is enforced, because the adapter does not run a child.
- Tests T-1 to T-14, planned. None is written. T-1 to T-12 need the live adapter. T-12 is a StreamData property, and StreamData is optional under ADR-E09. T-13 (a command not on `PATH` fails in `new/2`, and nothing is spawned) and T-14 (the child's environment is exactly the four variables above) are acceptance tests, by owner decision of 2026-12-03.
- Acceptance: the reference echo transporter is not in the repository. The owner waived the end-to-end check on 2026-11-28, and the waiver has not been decided.
- NFR-C21-1, a spawn plus one batch of 25 in under 100 ms, is a design budget that no test measures.
- The planned acceptance also asks that the protocol be copied into the transporter program's own documentation. That has not been done.
