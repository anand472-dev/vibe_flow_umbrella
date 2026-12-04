# Architecture

This document describes the shape of the `vf` umbrella: its apps and their dependencies, the behaviours that connect them, the supervision tree, the exit path, the data flow of a state-changing command and the testing architecture. Section numbers are kept, because other documents cite them.

Not covered here: §7 (storage layout) and §8 (packaging). This is a known gap.

## 1. Shape

One umbrella project, `vf`, with 17 apps grouped by layer (ADR-E01, amended 2026-11-30 and 2026-12-01 for `vf_semver`, which 2026-12-03 superseded: see below). Each app is a boundary.

Dependencies between apps run one way only. The graph is acyclic and checked by `mix xref graph --format cycles`.

```
vf_cli ─┬─> vf_pipeline ─┬─> vf_spool ──> vf_schema
        │                ├─> vf_delivery ──┬─> vf_telemetry
        │                │                 ├─> vf_waka
        │                │                 └─> vf_spool
        │                ├─> vf_git ──> vf_schema
        │                └─> vf_repo ──┬─> vf_config
        │                              └─> vf_git
        ├─> vf_commit ──┬─> vf_quality
        │               ├─> vf_ledger ──> vf_git
        │               └─> vf_pipeline
        └─> vf_config ──> vf_schema
  (vf_testrepo is a test-only dependency of most apps; see the 2026-12-04 changes)
```

Added 2026-11-30 (ADR-E01), with the edges the four apps need. Each edge points at apps that do not depend back on the new app, so the graph stays acyclic:

- `vf_cli` → `vf_branch`, `vf_composite`, `vf_release`, `vf_reconcile`
- `vf_reconcile` → `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_schema`
- `vf_branch` → `vf_config`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_reconcile`, `vf_schema`
- `vf_release` → `vf_config`, `vf_git`, `vf_pipeline`, `vf_quality`, `vf_repo`
- `vf_composite` → `vf_branch`, `vf_config`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_reconcile`, `vf_release`, `vf_repo`, `vf_schema`
- `vf_quality` → `vf_reconcile` (the `Finding` type, C09)

Built with the base-tip rule and `vf doctor` (2026-11-30), with the edges they need:

- `vf_config` → `vf_git` (the base-tip rule and the local `vf.*` layer are read through the git backend, C03)
- `vf_cli` → `vf_config`, `vf_git` (`vf doctor` reads the policy and git)

Added with the vf_waka build (wave 2, C20). The spec's Depends on gives `vf_waka` → `vf_config` (the `waka.*` and `privacy.*` keys) and `vf_waka` → `vf_schema` (the envelope). The spec's Used by names `vf_pipeline` (C06 writes one `waka` event per heartbeat), so `vf_pipeline` → `vf_waka` is recorded here as well; the `vf_pipeline` mix.exs adds it when C06 is built. Each edge points at apps that do not depend back on the new app, so the graph stays acyclic.

Built with the test runner (C08, wave 2), with the edges it needs. `vf_quality` depends on the three apps its spec names, and `vf_testrepo` is its test-only dependency (§9). The `vf_reconcile` edge listed above belongs to C09 and is not added here:

- `vf_quality` → `vf_config`, `vf_git`, `vf_schema`
- `vf_quality` → `vf_testrepo` (test only)

## 2. App mapping

| Elixir app | Responsibility | Runtime processes |
|---|---|---|
| `vf_config` | Policy layers (defaults < user < repo < local < runtime), the base-tip rule and the local `vf.*` layer (`Vf.Config.GitSource`, read through `vf_git`), the per-namespace `sinks` loader (JSON, ADR-E13), `VF_` runtime variables, and the agent name list `KNOWN_AGENTS` (owner, 2026-11-30). | none |
| `vf_git` | `Vf.Git.Backend` behaviour; `Vf.Git.Wrapper` (git_wrapper_ex, MVP) and `Vf.Git.CLI` (stub, not in MVP). Git is spawned only through `Vf.Exec` (ADR-E17). Reflog reasons and ref transactions. | Exec tasks |
| `vf_testrepo` | Test-only (checked 2026-12-04). Built: `Vf.TestRepo` (a template repository, copied per test) and `Vf.TestRepo.Tmp` (temporary paths). Not built: `TestEnv`, `FakeGit` and `FakeSink`. The agent fake is in `apps/vf_cli/test/support/fake_agent.ex`. Never in a release. | none |

Planned, not built, and therefore not in this build's first milestone: `git2` (ADR-E05), the forge adapters for Gitea, Forgejo, GitHub and GitLab (C16), and the agent adapters for agy, Claude and Codex (C18). Each keeps its seam: a behaviour in the owning app, with a stub that exits 2 "not available in this build". Choosing one of them at runtime is a loud error, never a silent fallback (ADR-E05, runtime exit 2).

## 3. Behaviours

| Spec | Elixir behaviour | Module that defines it | Implementations |
|---|---|---|---|
| `GitRepo` (C15) | `Vf.Git.Backend` | `vf_git` | `Vf.Git.Wrapper` (built); `Vf.Git.CLI` (stub); git2 dropped (ADR-E05) |
| `Sink` (C05) | `Vf.Delivery.Sink` | `vf_delivery` | `Vf.Delivery.OTLPFile`, `Vf.Delivery.TransporterFile`, test `FakeSink` |
| `Action` (C06) | `Vf.Pipeline.Action` | `vf_pipeline` | one per state-changing command module |
| `AgentRunner` (C18) | `Vf.Commit.Agent` | `vf_commit` | `Vf.Commit.Agent.Exec`, `Vf.Commit.Agent.Fake`; others planned |
| `Forge` (C16) | `Vf.Forge` | `vf_repo` | planned only |
| `Confirm` (C19) | a plain function passed in the options | `vf_commit` | CLI prompt, test stub |
| `ProcessRunner` (C18/C08) | `Vf.Exec` (a module, not a behaviour) | `vf_git` | one; wrapper git calls, recipes, agents and the transporter run through it (ADR-E17) |

Rule: a behaviour exists only where a second implementation exists or is planned in the specs. Otherwise it is a plain module. This keeps the code small and composable without a GenServer per concern.

Pure modules have no processes: schema, policy merge, git argument building, the waka builder, the trace builder, the gate rules and command parsing are functions.

## 4. OTP supervision

The CLI is a short-lived process. There is no delivery daemon in this build. The flush kick starts a detached OS process, not a supervised child.

```
Vf.Application                     (started by vf_cli for every invocation)
└── Vf.Run.Supervisor              (one_for_one, max_restarts: 0)
    ├── Vf.Interrupt               GenServer: SIGINT flag; second interrupt halts 130 at once
    ├── Vf.Telemetry.Collector     GenServer: spans, logs, metrics of this run
    ├── Vf.Exec.Supervisor         Task.Supervisor: git, recipes, agent, transporter processes
    └── Vf.Delivery.Flusher        GenServer, started only by `vf flush` (and its --background form)
```

- `max_restarts: 0`: a crash inside a run is a failed run. The run's exit code is decided by `Vf.CLI`, never by a restart. A restart would replay a recorded side effect.
- `Vf.Exec` is the one place processes are started. Each child has a timeout and is killed when `Vf.Interrupt` fires, so an interrupt never leaves a `git` running.
- Processes exist only for state, time or concurrency. Everything else is a function.

## 5. Exit path

`Vf.CLI.main/1` runs the command, collects its result (`{:ok, code}` or `{:error, code, message}`), prints the message to stderr, flushes telemetry, and calls `System.halt(code)`. Only these codes are used: 0, 1, 2, 3, 75, 127, 130, and the wrapped tool code with 0 mapped to 1. Delivery failures never change the code.

## 6. Data flow of a state-changing command

1. `Vf.CLI` parses argv (exit 2 on bad usage, nothing recorded), applies `-C`, reads `.env`, validates `--actor`.
2. `Vf.Pipeline` mints the command event id (UUIDv7) and never changes it.
3. Preflight: actor detection, tool check (127), spool open (75), repository discovery, policy merge.
4. Act: the command's `Action` runs its git and recipe calls through `Vf.Exec`. Interrupts are checked between steps.
5. Record: one batch frame in the spool with every event of the run, the `command` event last, written with one `fsync`.
6. Kick: start `vf flush --background` detached if due work exists and no flush is live (the kick never affects the exit).
7. Exit with the code from step 4.

Read-only commands skip 2 to 5 of the recording and still produce a `trace` event (owner rule, 2026-11-27: every command is traced).

## 9. Testing architecture

- Each app has its own `test/` directory and its coverage threshold, set per project (vf_config D18 and the ADR-E09 amendment; `mix test --cover` per app).
- `vf_testrepo` is a test-only path dependency of most apps (not `vf_commit`, `vf_interface`, `vf_test_mock` or `vf_waka`). It provides `Vf.TestRepo`, a template repository copied per test, and `Vf.TestRepo.Tmp`, temporary paths. The hermetic `TestEnv` that pins `VF_STATE_DIR` and `HOME` to a temporary directory, so no test touches the real state, is not built.
- End-to-end tests run the built `vf` against real temporary git repositories in `test/e2e/` at the root (no such directory exists in the repository yet), one golden path per shipped command.
- Golden fixtures are kept in each app's test/fixtures folder.

## Changes adopted in this design (2026-12-02)

These supersede the sections above where they differ.

- §1: remove `vf_config → vf_schema` and `vf_repo → vf_config`. Add `vf_pipeline → vf_config`, because the policy is resolved once at preflight (as §6 already says). Add `vf_config → vf_interface`.
- §1: `vf_config` depends on `vf_git` and `vf_interface` only.
- §2: add `vf_interface`. It holds the callbacks of the §3 behaviours only, with no processes and no runtime dependencies.
- §3: the behaviours are defined in `vf_interface` (the delivery sink, the pipeline action, the git backend, the forge, the commit agent and the transporter), not in their owning apps. The owning apps implement them. `Vf.Transport` is added to the table. `Vf.Git.Backend` lists the built callbacks only. The forge behaviour gains `release_by_tag`, `create_pr` and `pr_state`.
- §3: `Vf.Config` is a plain module, not a behaviour.
- §9: the coverage threshold is set per project, with defaults of 99, 0 and 0 and typical values of 99, 99 and 98 (2026-12-02). This supersedes any fixed 100% target.
- §1 and §2: `vf_release` owns the release phases and the forge upload, and depends on `vf_interface`. `vf_branch` owns the integrate action, and depends on `vf_interface` for the review calls.
- §6: the pipeline's preflight checks the git-flow rules for every state-changing action. Only the integrate action moves a long-running branch. Its steps are: preflight, the quality gate on the exact commit, the review request and its approval, the local rebase or fast-forward and push, cleanup, and the changelog and bump record.
- §6: the publish recipe is named `publish`, the default of `just.publish_recipe`. A failed publish step, including a failed upload, fails loudly with `publish-failed`.
- §3 and §6: the forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build.

## Changes adopted (2026-12-03)

These supersede the sections above where they differ.

- §1 and §4: the app that defines `Vf.Application` is `vf`, not `vf_cli`. `vf` is the escript entry point (ADR-E16), starts `Vf.Application` for every invocation, and depends on `vf_cli`. `vf_cli` is a library. The `vf_cli` escript edge in §1 and the "started by vf_cli" line in §4 are superseded.
- §2: add `vf` (the entry point and `Vf.Application`), `vf_changelog` and `vf_test_mock`.
- §2, `vf_changelog`: a new app with code in `lib`. It writes each change's changelog entry and bump type to `CHANGELOG.md` at the repo root, and it owns the semver computation. A change records its bump, and the topic's `defaultVersionBump` applies when it does not. A release applies the highest bump among its changes once, to the latest `vX.Y.Z` tag on master. The bump is not counted per change.
- §2, `vf_test_mock`: a new test-only app. It holds the transporter fake, `Vf.TestMock.FakeTransporter`, and any other test mock. Each test app that needs a mock depends on it.
- §3, `Forge`: the behaviour is in `vf_interface`, as the 2026-12-02 changes say. The implementations are in `vf_repo`: the Gitea, Forgejo, GitHub and GitLab adapters (stubs in this build), the api and wrapper transports (built), and `Vf.Forge.Registry`. No `ForgeFactory` is built or planned. The registry does its job.
- §6 and the changelog: each change writes its changelog entry in its own PR, before merge.
- §2: `vf_semver` (added 2026-12-01) is not an app. Its semver computation is in `vf_changelog`, which owns the changelog entries and the release bump (2026-12-03).
- §1: `vf_ledger` depends on `vf_interface`, and reaches git through the `Vf.Git.Backend` behaviour, as `vf_config` does. It does not depend on `vf_git` (2026-12-03).
- Backlog: CI that runs the quality gates on every PR. The gates run on the developer's machine until it is built.

## Changes checked against the apps (2026-12-04)

Checked against each app's `mix.exs`, `lib` and `test` on 2026-12-04. These supersede the sections above where they differ.

- **Apps.** The umbrella has 17 apps under `apps/`: vf, vf_changelog, vf_cli, vf_commit, vf_config, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka. Built, but not yet named in §1 or §2: `vf_flow` (the flow commands: init, clone, start, status, log, delete, rename and promote) and `vf_sign` (signed-commit flags). The apps named in §1 but not built (no directory under `apps/`) are `vf_branch`, `vf_composite`, `vf_release`, `vf_reconcile`, `vf_quality`, `vf_delivery` and `vf_telemetry`.
- **Runtime dependencies, from each `mix.exs`.**
  - `vf_waka` → `vf_interface` only.
  - `vf_commit` → `vf_interface` only. Not `vf_quality`, `vf_ledger` or `vf_pipeline`.
  - `vf_pipeline` → `vf_interface`, `vf_schema`, `vf_config`, `vf_git`. Not `vf_spool`, `vf_delivery` or `vf_repo`.
  - `vf_git` → `vf_interface`. Not `vf_schema`.
  - `vf_ledger` → `vf_interface`, `vf_schema`. It has a test-only dependency on `vf_git` (`only: :test`).
  - `vf_repo` → `vf_interface`, `vf_git`. No `vf_config`.
  - `vf_config` → `vf_interface`, `vf_git`.
  - `vf_cli` → `vf_interface`, `vf_config`, `vf_git`, `vf_repo`, `vf_commit`, `vf_pipeline`. Not the planned `vf_branch`, `vf_composite`, `vf_release` or `vf_reconcile`, and not `vf_flow`.
  - `vf_flow` → `vf_interface`, `vf_git`, `vf_pipeline`, `vf_ledger`, `vf_schema`, `vf_config`. The `vf_config` edge is the one recorded in vf_config §3.
  - `vf` (the entry) → `vf_cli`, `vf_flow`, `vf_pipeline`, `vf_spool`.
  - `vf_spool` → `vf_schema`. `vf_sign` → `vf_interface`, with a test-only `vf_git`.
  - `vf_interface`, `vf_schema`, `vf_changelog` and `vf_testrepo` have no runtime dependency. `vf_test_mock` → `vf_interface`, and no app depends on `vf_test_mock` yet.
- **Test-only dependency.** `vf_testrepo` is a test-only dependency of 12 of the other 16 apps. It is not a test dependency of `vf_commit`, `vf_interface`, `vf_test_mock` or `vf_waka`.
- **Test app contents.** `vf_testrepo` holds `Vf.TestRepo` and `Vf.TestRepo.Tmp`. The `TestEnv`, `FakeGit` and `FakeSink` of the §2 row are not built. The transporter fake is `Vf.TestMock.FakeTransporter` in `vf_test_mock`.
- **vf_waka is a stub.** `apps/vf_waka` holds one module, `Vf.Transport.Exec`, which refuses every batch as not available (vf_interface §10.4, ADR-E11). It is not a built transporter.
- **§9 e2e.** The `test/e2e/` directory named in §9 does not exist in the repository.
