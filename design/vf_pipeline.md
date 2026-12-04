# vf_pipeline: design

Status: the spec records as built the pipeline core, the interrupts (the signal mechanism is not built, see Design), the debug event, the trace, the flow events and the reflog tag. Preflight, the reconcile slot (C10) and the flush kick (vf_delivery) are wired. The reconcile slot does nothing until vf_reconcile exists. The C06 spec is the source of the Design section.

## C06 spec: vf_pipeline

### Purpose

The one pipeline every state-changing command runs: preflight → reconcile slot → act → record → flush kick. It gives each command an `Action` with a fixed contract, mints the event id, writes the spooled events (trace, command, and kind-specific events) in one batch frame after the act, handles interrupts, and sanitises argv. Not for: the git work itself (the Action does it), reconcile logic (C10, vf_reconcile, fills the slot).

### Depends on and used by

Depends on: C01 (vf_schema), vf_git (`Vf.Git.Backend`, `reflog_message`; the helper is not built in vf_git, see vf_git), vf_config, C04 (vf_spool), vf_delivery, C20 (vf_waka: heartbeat builder).

Used by: C07 (vf_ledger), C09 (vf_quality), C10 (vf_reconcile), C11 (vf_branch), C12 (vf_composite), C13 (vf_release), C14 (vf_cli), C19 (vf_commit); every state-changing command.

### Public API (frozen)

```elixir
defmodule Vf.Pipeline.Action do
  @moduledoc "Behaviour for the command Action. One implementation per state-changing command module."
  @callback name() :: String.t()                        # "commit", "start", "push", …
  @callback needs() :: :repo | :repo_optional | :no_repo
  @callback mutation() :: mutation() | nil              # nil for read-only and policy writes
  @callback preflight(cx :: Vf.Pipeline.Cx.t()) :: {:ok, Vf.Pipeline.Cx.t()} | {:error, error()}
  @callback act(cx :: Vf.Pipeline.Cx.t()) ::
              {:ok, act_outcome(), Vf.Pipeline.Cx.t()} | {:error, error()}  # may emit flow/commit/gate events via cx
end

defmodule Vf.Pipeline.Cx do
  @moduledoc "Event id, repo, policy, actor, env and the emitted events."
  @type t :: %__MODULE__{
          event_id: String.t(),
          repo: Vf.Repo.t() | nil,
          policy: Vf.Config.Policy.t(),
          actor: map(),
          env: map(),
          emitted: [Vf.Schema.Event.t()]
        }
  defstruct [:event_id, :repo, :policy, :actor, :env, emitted: []]
  @spec event_id(t()) :: String.t()              # UUIDv7, minted once before act; becomes the command event id (ADR-E02)
  @spec emit(t(), atom(), map()) :: t()          # kind: one of the event kinds
  @spec emit_flow(t(), atom(), [map()]) :: t()   # flow operation and the ref changes it made
end

defmodule Vf.Pipeline do
  @moduledoc "The only entry point of a command run. rule(), step(), error() and mutation() are tagged values (see Gaps)."
  @type act_outcome :: :pass | {:blocked, rule()} | {:override, rule()} | :stopped | :aborted | {:error, step()}
  @spec run(module(), [String.t()]) :: non_neg_integer()   # returns the exit code (vf_interface §3, R7)
  @spec sanitise([String.t()]) :: [String.t()]             # redacts secrets; "escape" flag where relevant
end
```

### Design

- Order: (1) resolve the repo per `needs`; (2) preflight (tools, policy, spool-writable, actor); (3) reconcile slot (run only when the action reconciles, default yes; a no-op until vf_reconcile exists); (4) act (mints `event_id` first, so reflogs can carry `vf: <cmd> <id>`); (5) record: one batch frame with the trace, any kind events, and the `command` event last, written with one `fsync`; (6) flush kick (vf_delivery), detached, after record.
- The pipeline starts no process itself. The flush kick belongs to vf_delivery. Git and recipes go through `Vf.Exec`.
- WakaTime (C20): when `waka.enabled` is true, step (5) also calls the vf_waka builder (`from_envelope`) on the command's envelope and writes one `waka` event per returned heartbeat, in the same batch frame and before `command`. When `waka.enabled` is false, no `waka` event is written (C20 I1).
- Trace: every command produces one, read-only ones included (owner, 2026-11-27). A state-changing command writes it through the same spool, before `command`. A read-only command writes it alone, with no `command` event. Its data embeds the run's spans, logs and metrics as OTLP/JSON, delivered by the `otlp` sink (vf_delivery). `policy` writes produce no trace.
- Exit 75 when the record write fails after act. The message says the work happened and was not recorded.
- Interrupt (`Vf.Interrupt`, one process per run): a second Ctrl-C exits 130 at once. An interrupt before act records nothing and exits 130. During act it records `interrupted` and exits 130. The signal mechanism is not built; this is the contract it must meet. PL-3 to PL-5 wait on its build.
- `sanitise` redacts `-m`/`--message`/`-F`/`--file`/`--author`/`-c`/`--config-env` values for `vf git`, strips URL userinfo, and applies `privacy.send_file_paths = none` to paths.

### Invariants

- I1: Every state-changing action records exactly one `command` event, last in its batch frame, with the same id as the reflog message.
- I2: The event id is minted before act and never changes.
- I3 (owner, 2026-11-27): the software-telemetry stream carries no git-derived data. The `trace` event and its OTLP/JSON payload are built with an envelope that has no `repo`, `branch`, `worktree` or `actor.human`, and the payload holds only the command name, exit code, duration and the vf and service versions. The `command` and `waka` events are not affected.
- I3: Nothing is recorded for a `needs = NoRepo` action that has no mutation.
- I4: A record failure never leaves a silent change: the exit code is 75 and the message names the lost record.
- I5: `sanitise` never outputs a redacted value.

### Tests

The rows marked hermetic test environment need that environment, which is not built (ARCHITECTURE.md §9).

| ID    | Kind                                                                                               | Case                                                                                             | Assertion                                                                                                       |
| ----- | -------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------- |
| PL-1  | ExUnit, hermetic test environment                                                                  | `commit`-like action with a fake act                                                             | one trace then one command event, same batch frame                                                              |
| PL-2  | ExUnit, real git, hermetic test environment                                                        | record fails (inject)                                                                            | exit 75, act's git change present, message names it                                                             |
| PL-3  | ExUnit, hermetic test environment                                                                  | interrupt before act                                                                             | exit 130, zero events                                                                                           |
| PL-4  | ExUnit, hermetic test environment                                                                  | interrupt during act                                                                             | `interrupted` command event, exit 130                                                                           |
| PL-5  | ExUnit, hermetic test environment                                                                  | second Ctrl-C                                                                                    | exit 130 immediately                                                                                            |
| PL-6  | ExUnit                                                                                             | `sanitise` `vf git commit -m secret`                                                             | value replaced, flag kept                                                                                       |
| PL-7  | ExUnit                                                                                             | URL with userinfo                                                                                | userinfo stripped                                                                                               |
| PL-8  | ExUnit                                                                                             | `send_file_paths = none`                                                                         | no path in data                                                                                                 |
| PL-9  | ExUnit, hermetic test environment                                                                  | `vf debug event`                                                                                 | `debug` then `command`; id printed (exit 0)                                                                     |
| PL-10 | ExUnit, hermetic test environment                                                                  | bad debug input                                                                                  | exit 2, nothing recorded                                                                                        |
| PL-11 | ExUnit, hermetic test environment                                                                  | policy write                                                                                     | no trace recorded                                                                                               |
| PL-12 | ExUnit, real git, hermetic test environment, golden fixture kept in the app's test/fixtures folder | command event for a `start` with refs_changed                                                    | matches the golden fixture                                                                                      |
| PL-13 | ExUnit, hermetic test environment                                                                  | flush-kick called after record                                                                   | spawns once (or skipped under `VF_NO_FLUSH`)                                                                    |
| PL-14 | ExUnit                                                                                             | event id equal to reflog message id                                                              | I2                                                                                                              |
| PL-15 | ExUnit, real git, hermetic test environment                                                        | `waka.enabled = true`, commit of 3 files                                                         | three `waka` events, same batch frame, before `command` (C20 W-8 inverse)                                       |
| PL-16 | ExUnit, real git, hermetic test environment                                                        | `waka.enabled = false`, same commit                                                              | zero `waka` events; `command` event still written (C20 I1, W-8)                                                 |
| PL-17 | ExUnit, real git, hermetic test environment                                                        | `vf commit` on branch `feature/x` in a worktree                                                  | the `trace` event has no `repo`, `branch`, `worktree` or `actor.human`; the `command` event still has them (I3) |
| PL-18 | ExUnit                                                                                             | the trace builder's `finish` on a run with a repository path, branch and commit in its arguments | the OTLP payload holds only `vf.command`, `process.exit.code`, duration and `service.*` (I3)                    |
| PL-19 | ExUnit, hermetic test environment                                                                  | read-only command (`vf status`)                                                                  | one `trace` event, no `command` event; OTLP payload has the run's span and metrics (owner, 2026-11-27)          |

### Non-functional requirements

- NFR-C06-1: Pipeline overhead (preflight + record + kick, excluding act) < 25 ms on a warm spool (design budget, not asserted).
- NFR-C06-2: One batch frame and one `fsync` per run.

### Acceptance

- [ ] PL-1..PL-19 pass; the app meets its coverage threshold, which is set per project (vf_config D18; ADR-E09).
- [ ] Every command in C11 (vf_branch), C12 (vf_composite), C13 (vf_release) and C14 (vf_cli) implements `Action` and passes its "records" test.
- [ ] Reflog `vf: <command> <id>` matches the command event id in a real repo (C02).

### Out of scope

Reconcile logic (C10), commit and gate events (C07, C09), composites' step engine (C12).

### Gaps

Owned gap items, in plain words:

- the pipeline core
- argv sanitising
- interrupts
- the debug event
- the heartbeat bypass
- wiring the commands to the pipeline (pipeline half)
- the reflog tag (pipeline half)
- flow events
- the instance id in the start event
- recording ref changes in flow events
- the command event and its tag (pipeline half)
- the reconcile slot (slot only)

Open issues:

- The signal mechanism for interrupts is not built. Until it is, PL-3 to PL-5 cannot be closed, and interrupted runs are not verified.
- The reconcile slot does nothing until vf_reconcile exists. Whether the slot is a behaviour or an injected function is not decided.
- The types `rule()`, `step()`, `error()` and `mutation()` are not spelled out, so their tags are open.
