# C06 vf_pipeline

Migrated from C06-vibe_pipeline.md (Rust build). Elixir app(s): vf_pipeline.

## Purpose

The one pipeline every state-changing command runs (D5): preflight → reconcile slot → act → record → flush-kick.
It gives each command an `Action` with a fixed contract, mints the event id, writes the spooled events (trace,
command, and kind-specific events) in one batch frame after the act (ADR-E03), handles interrupts, and sanitises argv.
Not for: the git work itself (the Action does it), reconcile logic (C10 fills the slot).

## Status

Rust build status: built (M3 pipeline-core, interrupts, debug-event; M4 trace; M5 flow events, reflog tag). Preflight,
reconcile slot (C10) and flush-kick (C05) are wired; reconcile is a no-op until C10 lands.

## Gaps owned

F4-pipeline-core, F4-argv-sanitise, F4-interrupts, F4-debug-event, F4-heartbeat-bypass (D2), F4-wire-commands (the
pipeline half), F4-reflog-tag (the pipeline half), FL1-flow-events, FL2-start-event (instance id), FL3-record-refs,
C6-event-and-tag (the pipeline half), C5-pipeline-slot (slot only).

## Depends on / Used by

Depends on: C01 (vf_schema), C15 (vf_git: `Vf.Git.Backend`, `reflog_message`), C03 (vf_config), C04 (vf_spool), C05
(vf_delivery), C20 (vf_waka: heartbeat builder).
Used by: C07 (vf_ledger), C09 (vf_quality), C10 (vf_reconcile), C11 (vf_branch), C12 (vf_composite), C13 (vf_release), C14 (vf_cli), C19 (vf_commit); every
state-changing command.

## Public API (frozen)

```elixir
defmodule Vf.Pipeline.Action do
  @moduledoc "Behaviour for the C06 Action. One implementation per state-changing command module (ARCHITECTURE §3)."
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
  @spec emit(t(), atom(), map()) :: t()          # kind: one of the F-1 kinds
  @spec emit_flow(t(), atom(), [map()]) :: t()   # flow operation and the ref changes it made
end

defmodule Vf.Pipeline do
  @moduledoc "The only entry point of a command run. rule(), step(), error() and mutation() are tagged values (Review findings)."
  @type act_outcome :: :pass | {:blocked, rule()} | {:override, rule()} | :stopped | :aborted | {:error, step()}
  @spec run(module(), [String.t()]) :: non_neg_integer()   # returns the exit code (NFR-E6)
  @spec sanitise([String.t()]) :: [String.t()]             # redacts secrets; "escape" flag where relevant
end
```

## Design

- Order: (1) resolve repo per `needs`; (2) preflight (tools, policy, spool-writable, actor); (3) reconcile slot (run only when the action reconciles, default yes; no-op until C10); (4) act (mints `event_id` first, so reflogs can carry `vf: <cmd> <id>`); (5) record: one batch frame (ADR-E03) with the trace, any kind events, and the `command` event last, written with one `fsync` (NFR-E8); (6) flush-kick (C05), detached, after record.
- WakaTime (ADR-0003, C20): when `waka.enabled` is true, step (5) also calls the vf_waka builder (`from_envelope`) on the command's envelope and writes one `waka` event per returned heartbeat, in the same batch frame and before `command`. When `waka.enabled` is false, no `waka` event is written (I1 of C20).
- Trace (D2): every command produces one, read-only ones included (owner, 2026-11-27). A state-changing command writes it through the same spool, before `command`. A read-only command writes it alone, with no `command` event. Its data embeds the run's spans, logs and metrics as OTLP/JSON, delivered by the `otlp` sink (C05). `policy` writes produce no trace.
- Exit 75 when the record write fails after act. The message says the work happened and was not recorded.
- Interrupt (`Vf.Interrupt`, ADR-E06): a second Ctrl-C exits 130 at once. An interrupt before act records nothing and exits 130. During act it records `interrupted` and exits 130. The signal mechanism is pending the ADR-E06 spike; this is the contract to keep.
- `sanitise` redacts `-m`/`--message`/`-F`/`--file`/`--author`/`-c`/`--config-env` values for `vf git`, strips URL userinfo, and applies `privacy.send_file_paths = none` to paths.

## Invariants

- I1: Every state-changing action records exactly one `command` event, last in its batch frame, with the same id as the reflog message.
- I2: The event id is minted before act and never changes.
- I3 (owner, 2026-11-27): the software-telemetry stream carries no git-derived data. The `trace` event and its OTLP/JSON payload are built with an envelope that has no `repo`, `branch`, `worktree` or `actor.human`, and the payload holds only the command name, exit code, duration and the vf and service versions. The `command` and `waka` events are not affected.
- I3: Nothing is recorded for a `needs = NoRepo` action that has no mutation.
- I4: A record failure never leaves a silent change: the exit code is 75 and the message names the lost record.
- I5: `sanitise` never outputs a redacted value.

## Tests

| ID    | Kind                                                                       | Case                                                                                             | Assertion                                                                                                       |
| ----- | -------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------- |
| PL-1  | ExUnit, Vf.TestSupport.TestEnv                                             | `commit`-like action with a fake act                                                             | one trace then one command event, same batch frame                                                              |
| PL-2  | ExUnit, real git, Vf.TestSupport.TestEnv                                   | record fails (inject)                                                                            | exit 75, act's git change present, message names it                                                             |
| PL-3  | ExUnit, Vf.TestSupport.TestEnv                                             | interrupt before act                                                                             | exit 130, zero events                                                                                           |
| PL-4  | ExUnit, Vf.TestSupport.TestEnv                                             | interrupt during act                                                                             | `interrupted` command event, exit 130                                                                           |
| PL-5  | ExUnit, Vf.TestSupport.TestEnv                                             | second Ctrl-C                                                                                    | exit 130 immediately                                                                                            |
| PL-6  | ExUnit                                                                     | `sanitise` `vf git commit -m secret`                                                             | value replaced, flag kept                                                                                       |
| PL-7  | ExUnit                                                                     | URL with userinfo                                                                                | userinfo stripped                                                                                               |
| PL-8  | ExUnit                                                                     | `send_file_paths = none`                                                                         | no path in data                                                                                                 |
| PL-9  | ExUnit, Vf.TestSupport.TestEnv                                             | `vf debug event`                                                                                 | `debug` then `command`; id printed (exit 0)                                                                     |
| PL-10 | ExUnit, Vf.TestSupport.TestEnv                                             | bad debug input                                                                                  | exit 2, nothing recorded                                                                                        |
| PL-11 | ExUnit, Vf.TestSupport.TestEnv                                             | policy write                                                                                     | no trace recorded (D2)                                                                                          |
| PL-12 | ExUnit, real git, Vf.TestSupport.TestEnv, golden fixture (REQUIREMENTS §4) | command event for a `start` with refs_changed                                                    | matches the golden fixture                                                                                      |
| PL-13 | ExUnit, Vf.TestSupport.TestEnv                                             | flush-kick called after record                                                                   | spawns once (or skipped under `VF_NO_FLUSH`)                                                                    |
| PL-14 | ExUnit                                                                     | event id equal to reflog message id                                                              | I2                                                                                                              |
| PL-15 | ExUnit, real git, Vf.TestSupport.TestEnv                                   | `waka.enabled = true`, commit of 3 files                                                         | three `waka` events, same batch frame, before `command` (C20 W-8 inverse)                                       |
| PL-16 | ExUnit, real git, Vf.TestSupport.TestEnv                                   | `waka.enabled = false`, same commit                                                              | zero `waka` events; `command` event still written (C20 I1, W-8)                                                 |
| PL-17 | ExUnit, real git, Vf.TestSupport.TestEnv                                   | `vf commit` on branch `feature/x` in a worktree                                                  | the `trace` event has no `repo`, `branch`, `worktree` or `actor.human`; the `command` event still has them (I3) |
| PL-18 | ExUnit                                                                     | the trace builder's `finish` on a run with a repository path, branch and commit in its arguments | the OTLP payload holds only `vf.command`, `process.exit.code`, duration and `service.*` (I3)                    |
| PL-19 | ExUnit, Vf.TestSupport.TestEnv                                             | read-only command (`vf status`)                                                                  | one `trace` event, no `command` event; OTLP payload has the run's span and metrics (D2, owner 2026-11-27)       |

## Non-functional requirements

- NFR-C06-1: Pipeline overhead (preflight + record + kick, excluding act) < 25 ms on a warm spool (design budget, not asserted; ADR-E10).
- NFR-C06-2: One batch frame and one `fsync` per run (replaces the Rust "one SQLite transaction per run (NFR-8)"; NFR-E8, ADR-E03).

## Acceptance

- [ ] PL-1..PL-19 pass; 100% lines and functions (NFR-E1, ADR-E09).
- [ ] Every command in C11, C12, C13 and C14 implements `Action` and passes its "records" test.
- [ ] Reflog `vf: <command> <id>` matches the command event id in a real repo (C02, R-5).

## Out of scope

Reconcile findings (C10), commit and gate events (C07/C09), composites' step engine (C12).

## Migration notes

- Names: the Rust `vibe_pipeline` crate becomes `vf_pipeline` with modules `Vf.Pipeline.*` (ADR-E01, ADR-E12).
- Rust `Action` -> `Vf.Pipeline.Action` behaviour (ARCHITECTURE §3). Callbacks take no receiver, since each command is its own module (no ADR-E; trait-to-behaviour rule).
- The `&mut Cx` argument -> the updated `Cx` returned with each result, since Elixir values are immutable (no ADR-E; ownership rule).
- Results of `act` and `preflight` -> `{:ok, value, cx}` or `{:ok, cx}` with `{:error, error}` (no ADR-E; syntax mapping).
- `ActOutcome` variants -> atoms and tagged tuples; `Error(Step)` -> `{:error, step}` (no ADR-E; syntax mapping).
- Optional `Mutation` -> `mutation() | nil` (no ADR-E; syntax mapping).
- `Needs` values -> atoms; kinds and flow operations -> atoms from the F-1 kind set (ADR-E12).
- `ExitCode` -> the integer exit code of the NFR-E6 table (NFR-E6).
- Transaction -> one batch frame with one `fsync` (ADR-E03, NFR-E8). The per-run budget is NFR-8 replaced by NFR-E8.
- Event id: UUIDv7 from the app's own module (ADR-E02).
- `vibe_waka::from_envelope` -> the vf_waka builder (ADR-E01, app boundary).
- `Interrupt` -> `Vf.Interrupt`, one process per run; the mechanism is the ADR-E06 launcher (adopted 2026-12-01), and PL-3..PL-5 wait on its build, not on the spike.
- Process spawn: the pipeline starts no process itself. The flush kick belongs to vf_delivery (ADR-E07); git and recipes go through `Vf.Exec` (NFR-E4, ADR-E02).
- Per-operation budget NFR-C06-1 -> design budget, not asserted (ADR-E10).
- Test kinds: `integration` rows use `Vf.TestSupport.TestEnv` (NFR-E3), with real git where the case names a commit, worktree, branch or refs (no ADR-E; kind mapping from the migration brief). `unit` -> ExUnit. Snapshot rows -> golden fixtures (REQUIREMENTS §4).
- Coverage: 100% lines and functions, no region metric (ADR-E09, NFR-E1).

## Review findings

- Missing graph edge: step (5) calls the C20 builder (PL-15, PL-16), but ARCHITECTURE §1 has no vf_pipeline -> vf_waka edge (vf_waka appears under vf_delivery only). Architect to add the edge or move the call.
- Reconcile slot: the handover `vf_pipeline.md` says `ReconcileSlot` is a behaviour defined here and implemented by vf_reconcile, injected by vf_cli. ARCHITECTURE §3 lists no such behaviour and allows one only with a second planned implementation; the Rust C06 has a no-op slot until C10. Owner decision: behaviour, or an injected function.
- Interrupt mechanism (PL-3..PL-5, the second-interrupt rule): ADR-E06 spike pending. Until it lands, these rows cannot be closed, and interrupted runs are "not verified" in the milestone report.
- Handover drift: `vf_pipeline.md` lists `ctrlc` and `jason` as external packages. ADR-E02 forbids runtime packages and uses the `JSON` module; ADR-E06 names `:os.set_signal/2` as the spike target, not ctrlc. Its dependency list omits vf_repo (step 1 resolves the repo) and does not match ARCHITECTURE §1.
- Handover used: `vf_pipeline.md`. Its "Done when" requires line coverage only (NFR-E1 also requires functions).
- C02 appears twice in ARCHITECTURE §2: `vibe_repo` is listed under vf_git (CLI backend) and under vf_repo (repo model). This spec cites C02 (R-5) without an app. Architect to decide which app owns C02.
- C11 (branch) and C12 (composite) are used here, and by C10 and C13, but ARCHITECTURE §2 assigns them no app.
- `rule()`, `step()`, `error()` and `mutation()` are not spelled out in C06; their tags are open. Same gap as C05.
- Budget NFR-C06-1 is a design budget, not asserted (owner, 2026-11-30).
