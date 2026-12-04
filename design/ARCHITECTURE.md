# Architecture

This document describes the shape of the `vf` umbrella: its apps and their dependencies, the behaviours that connect them, the supervision tree, the exit path, the data flow of a state-changing command and the testing architecture. Section numbers are kept, because other documents cite them.

Not covered here: §8 (packaging). This is a known gap. The storage layout is §7, and the decision behind it is ADR-E18 (`design/DECISIONS.md`).

## 1. Shape

One umbrella project, `vf`, with 21 apps grouped by layer (ADR-E01, amended 2026-11-30 and 2026-12-01 for `vf_semver`, which 2026-12-03 superseded: see below). Each app is a boundary.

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

| Elixir app    | Responsibility                                                                                                                                                                                                                                                                       | Runtime processes |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------- |
| `vf_config`   | Policy layers (defaults < user < repo < local < runtime), the base-tip rule and the local `vf.*` layer (`Vf.Config.GitSource`, read through `vf_git`), the per-namespace `sinks` loader (JSON), `VF_` runtime variables, and the agent name list `KNOWN_AGENTS` (owner, 2026-11-30). | none              |
| `vf_git`      | `Vf.Git.Backend` behaviour; `Vf.Git.Wrapper` (git_wrapper_ex, MVP) and `Vf.Git.CLI` (stub, not in MVP). Git is spawned only through `Vf.Exec` (ADR-E17). Reflog reasons and ref transactions.                                                                                        | Exec tasks        |
| `vf_testrepo` | Test-only (checked 2026-12-04). Built: `Vf.TestRepo` (a template repository, copied per test) and `Vf.TestRepo.Tmp` (temporary paths). Not built: `TestEnv`, `FakeGit` and `FakeSink`. The agent fake is in `apps/vf_cli/test/support/fake_agent.ex`. Never in a release.            | none              |

Planned, not built, and therefore not in this build's first milestone: `git2`, the forge adapters for Gitea, Forgejo, GitHub and GitLab (C16), and the agent adapters for agy, Claude and Codex (C18). Each keeps its seam: a behaviour in the owning app, with a stub that exits 2 "not available in this build". Choosing one of them at runtime is a loud error, never a silent fallback (runtime exit 2).

## 3. Behaviours

| Spec                      | Elixir behaviour                       | Module that defines it | Implementations                                                                      |
| ------------------------- | -------------------------------------- | ---------------------- | ------------------------------------------------------------------------------------ |
| `GitRepo` (C15)           | `Vf.Git.Backend`                       | `vf_git`               | `Vf.Git.Wrapper` (built); `Vf.Git.CLI` (stub); git2 dropped                          |
| `Sink` (C05)              | `Vf.Delivery.Sink`                     | `vf_delivery`          | `Vf.Delivery.OTLPFile`, `Vf.Delivery.TransporterFile`, test `FakeSink`               |
| `Action` (C06)            | `Vf.Pipeline.Action`                   | `vf_pipeline`          | one per state-changing command module                                                |
| `AgentRunner` (C18)       | `Vf.Commit.Agent`                      | `vf_commit`            | `Vf.Commit.Agent.Exec`, `Vf.Commit.Agent.Fake`; others planned                       |
| `Forge` (C16)             | `Vf.Forge`                             | `vf_repo`              | planned only                                                                         |
| `Confirm` (C19)           | a plain function passed in the options | `vf_commit`            | CLI prompt, test stub                                                                |
| `ProcessRunner` (C18/C08) | `Vf.Exec` (a module, not a behaviour)  | `vf_git`               | one; wrapper git calls, recipes, agents and the transporter run through it (ADR-E17) |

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
5. Record: one batch frame in the spool with every event of the run, the `command` event last, written with one `fsync`. The places where the state lives are in §7, and the decision is ADR-E18 (`design/DECISIONS.md`).
6. Kick: start `vf flush --background` detached if due work exists and no flush is live (the kick never affects the exit).
7. Exit with the code from step 4.

Read-only commands (an action whose `mutation/0` is nil) write nothing at step 5: `Vf.Pipeline.Record` returns without a batch, so the spool gets no `trace` event and no `command` event, and step 6 does not run. The trace is built in memory and then dropped. The owner rule of 2026-11-27, that every command is traced, is not in the code; `design/vf_pipeline.md` still states it. A read-only action can still write state through its own code: `vf flush` writes the sink state, the sink files and the flush lock, all outside git (ADR-E18).

## 7. Storage layout

vf keeps its state in two places. The repository's git directory holds what a repository shares: refs, notes, the local config and one composite run file. The state directory holds what one machine needs. Nothing is kept in a database. The decision is ADR-E18 (`design/DECISIONS.md`). This section gives the layout, the writers and the locks. Checked against the code on 2026-12-04 (`vf_spool`, `vf_schema`, `vf_delivery`, `vf_ledger`, `vf_composite`, `vf_config`, `vf_flow` and `Vf.Main`).

### 7.1 The state directory

The state directory is the first of these that is set. An empty variable counts as unset (`Vf.Spool.PathEnv`, `Vf.Main`):

1. `VF_STATE_DIR`;
2. `$XDG_STATE_HOME/vf`, or `%LOCALAPPDATA%\vf` on Windows;
3. `~/.local/state/vf`.

A command that writes needs the directory. Without one it exits 75 and names the variables to set. A read-only command opens no spool, so it runs without one.

| Path under the state directory | Written by                                     | Format                                                                                         | Lock and write rule                                                                                                  |
| ------------------------------ | ---------------------------------------------- | ---------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `spool/segments/events.ndjson` | `Vf.Spool.write_batch/2`                       | batch frames: a JSON array of the run's envelopes, then a marker `{"frame": n, "sha256": ...}` | appended, with one `fsync` per frame; a reader drops a torn tail and accepts a frame only when both lines match      |
| `spool/schema`                 | `Vf.Schema.Spool.migrate/1`                    | one decimal number and a newline: the migrations run so far                                    | replaced through `schema.tmp`, synced and renamed; a newer version is never written                                  |
| `spool/writer.lock`            | `Vf.Spool.open_spool/1`                        | empty file                                                                                     | created with `O_EXCL`, removed on close, never cleared automatically; while it exists a writer exits 75 and names it |
| `sink-state/<key>.json`        | `Vf.Delivery.State`                            | one JSON document per sink: the cursor, the claim lease and the breaker                        | replaced as a whole through a temporary file, synced and renamed                                                     |
| `sinks/<key>.<kind>.ndjson`    | the file sinks `otlp` and `transporter`        | one line per event                                                                             | appended as whole lines and synced before the sink acknowledges                                                      |
| `flush.lock`                   | `Vf.Delivery.Lock`, held by a background flush | file                                                                                           | created with `O_EXCL`; a lock older than five minutes is stale and removed when found                                |
| `state/attested.json`          | `Vf.Ledger.Cache`                              | one JSON document: one row per attested commit, keyed by repository and commit                 | replaced as a whole; no lock; derived from the notes and never the source of truth, so `rebuild/2` makes it again    |

The `reconcile_state` migration (`Vf.Schema.Spool`) has no file yet, because `vf_reconcile` is not built.

### 7.2 The git directory

These paths are inside the repository. Git's own paths come from `git rev-parse --git-dir` and `--git-common-dir`.

| Item                                  | Where                                                 | Written by                                                           | Rule                                                                                                                                                                          |
| ------------------------------------- | ----------------------------------------------------- | -------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| branches, tags, worktrees and commits | `refs/heads/*`, `refs/tags/*`, the worktree list      | vf's ref transactions (`Vf.Git.Backend`)                             | a ref moves only if its old value still matches (`git update-ref --stdin`), otherwise the transaction is refused as `moved`; the reflog message is `vf: <command> <event id>` |
| attestations                          | `refs/notes/vibeflow`                                 | `Vf.Ledger`                                                          | one note per attested commit, one attestation per line; it moves with the branch in one transaction                                                                           |
| staged attestation                    | `refs/notes/vf-tmp/<event id>`                        | `Vf.Ledger.stage_note/2`                                             | deleted when its transaction lands, or by `discard/2` when it does not                                                                                                        |
| branch model and topic keys           | `gitflow.*` in the local config (`.git/config`)       | `vf init`, `vf start`, `vf rename` and `vf delete` (`Vf.Flow.Store`) | read by the flow verbs; shared by every worktree                                                                                                                              |
| namespace                             | `vf.namespace` in the local config                    | `vf init --namespace`                                                | read by `Vf.Config`; the other `vf.*` keys are only read                                                                                                                      |
| worktree exclusion                    | `.wt/` in `info/exclude`                              | `vf init`                                                            | git's own exclude file                                                                                                                                                        |
| topic worktrees                       | `.wt/<branch>` (`gitflow.branch.<type>.worktreepath`) | `vf start`                                                           | removed with the topic by `vf delete`                                                                                                                                         |
| composite run                         | `vf-composite.json` in the common git directory       | `Vf.Composite.State`                                                 | written as `vf-composite.json.tmp` and renamed; present only while a run is open; a file that does not decode is refused, never crashed on                                    |

### 7.3 Policy files (read only)

- **Repository.** `.vibeflow.json`, `.vf.json`, `.config/vibeflow.json` or `.config/vf.json`. Only one of these may exist, or the run is a precondition error (exit 2). The file is read from the working tree. In a linked worktree, or during a stopped rebase, whose branch has a `gitflow.branch.<branch>.base` key, it is read from the tip of that base branch (the base-tip rule, `Vf.Config.GitSource`).
- **User.** `vibeflow.json` or `vf.json` in `$XDG_CONFIG_HOME`, or in `~/.config` when that is unset or empty. Policy reads only the object of the repository's namespace, and none is read when the repository has no namespace. The delivery sinks are read from the `sinks` array of every namespace object (`design/vf_config.md`, section 4).
- **`.env`.** The repository root's `.env` is read when it exists, and never written.

### 7.4 Rules for every path

- A batch frame is one write and one `fsync`. The reader keeps only complete frames.
- A JSON document is replaced whole: it is written to a temporary file, synced and renamed over the old one, so a crash keeps the old document or the new one.
- An exclusive lock is a file created with `O_EXCL`, so exactly one caller gets it. `spool/writer.lock` is never removed by vf except on close; a stale `flush.lock` is removed when a flush finds it.
- A ref or a note moves only in a transaction that names its old value.

### 7.5 Not built

- Resolving `VF_STATE_DIR` for the attested cache. `Vf.Ledger.Cache` takes its path from the caller, and no command writes the cache yet.
- Spool compaction (Q3 in `Vf.Spool`).
- The reconcile state file (its migration exists, `vf_reconcile` does not).
- A lock for the sink file (`design/vf_delivery.md`: not settled).
- Windows paths are compiled but not run in this build (NFR-E9).

## 9. Testing architecture

- Each app has its own `test/` directory and its coverage threshold, set per project (vf_config D18 and the ADR-E09 amendment; `mix test --cover` per app).
- `vf_testrepo` is a test-only path dependency of most apps (not `vf_interface`, `vf_test_mock` or `vf_waka`). It provides `Vf.TestRepo`, a template repository copied per test, and `Vf.TestRepo.Tmp`, temporary paths. The hermetic `TestEnv` that pins `VF_STATE_DIR` and `HOME` to a temporary directory, so no test touches the real state, is not built.
- End-to-end tests run the built `vf` against real temporary git repositories in `test/e2e/` at the root (no such directory exists in the repository yet), one golden path per shipped command.
- Golden fixtures are kept in each app's test/fixtures folder. A fixture that holds a hash is compared by structure and length, and byte for byte only when it holds no hash (`design/vf_config.md`, P-11, is the case of the policy fingerprint).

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

- **Apps.** The umbrella has 21 apps under `apps/`: vf, vf_changelog, vf_cli, vf_commit, vf_composite, vf_config, vf_delivery, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_quality, vf_release, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka. Built, but not yet named in §1 or §2: `vf_flow` (the flow commands: init, clone, start, status, log, delete, rename and promote) and `vf_sign` (signed-commit flags). `vf_composite`, `vf_delivery`, `vf_quality` and `vf_release` are built too; an earlier version of this section listed them as not built. The apps named in §1 with no directory under `apps/` are `vf_branch`, `vf_reconcile` and `vf_telemetry`.
- **Runtime dependencies, from each `mix.exs`.** Test-only dependencies are in brackets.
  - `vf` → `vf_cli`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_git`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_release`, `vf_schema`, `vf_spool` [`vf_test_mock`, `vf_testrepo`].
  - `vf_cli` → `vf_commit`, `vf_config`, `vf_git`, `vf_interface`, `vf_pipeline`, `vf_repo` [`vf_testrepo`].
  - `vf_commit` → `vf_config`, `vf_git`, `vf_interface`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_schema`, `vf_sign` [`vf_testrepo`].
  - `vf_composite` → `vf_config`, `vf_flow`, `vf_git`, `vf_interface`, `vf_ledger`, `vf_pipeline`, `vf_quality`, `vf_schema` [`vf_testrepo`].
  - `vf_config` → `vf_git`, `vf_interface` [`vf_testrepo`].
  - `vf_delivery` → `vf_config`, `vf_interface`, `vf_schema`, `vf_spool` [`vf_testrepo`].
  - `vf_flow` → `vf_config`, `vf_git`, `vf_interface`, `vf_ledger`, `vf_pipeline`, `vf_repo`, `vf_schema` [`vf_test_mock`, `vf_testrepo`].
  - `vf_git` → `vf_interface` [`vf_testrepo`].
  - `vf_ledger` → `vf_interface`, `vf_schema` [`vf_git`, `vf_testrepo`].
  - `vf_pipeline` → `vf_config`, `vf_git`, `vf_interface`, `vf_schema` [`vf_testrepo`].
  - `vf_quality` → `vf_config`, `vf_git`, `vf_interface` [`vf_testrepo`].
  - `vf_release` → `vf_config`, `vf_git`, `vf_interface`, `vf_pipeline`, `vf_repo` [`vf_test_mock`, `vf_testrepo`].
  - `vf_repo` → `vf_git`, `vf_interface` [`vf_test_mock`, `vf_testrepo`].
  - `vf_sign` → `vf_interface` [`vf_git`, `vf_testrepo`].
  - `vf_spool` → `vf_schema` [`vf_testrepo`].
  - `vf_test_mock` → `vf_interface`. `vf_waka` → `vf_interface`.
  - `vf_changelog`, `vf_interface`, `vf_schema` and `vf_testrepo` have no runtime dependency.
- **Test-only dependency.** `vf_testrepo` is a test-only dependency of 17 of the other 20 apps. It is not a test dependency of `vf_interface`, `vf_test_mock` or `vf_waka`. `vf_test_mock` is a test-only dependency of `vf`, `vf_flow`, `vf_release` and `vf_repo`.
- **Test app contents.** `vf_testrepo` holds `Vf.TestRepo` and `Vf.TestRepo.Tmp`. The `TestEnv`, `FakeGit` and `FakeSink` of the §2 row are not built. The transporter fake is `Vf.TestMock.FakeTransporter` in `vf_test_mock`.
- **vf_waka is a stub.** `apps/vf_waka` holds one module, `Vf.Transport.Exec`, which refuses every batch as not available (vf_interface §10.4, ADR-E11). It is not a built transporter.
- **§9 e2e.** The `test/e2e/` directory named in §9 does not exist in the repository.
