# Architecture

This document describes the shape of the `vf` umbrella as the code builds it on 2026-12-04: its apps and their dependencies, the behaviours that connect them, the supervision tree, the exit path, the data flow of a state-changing command, the storage layout and the testing setup. Plans that the code does not build are in §10 (Not built), not in the sections above. Section numbers are kept, because other documents cite them.

Not covered here: §8 (packaging). This is a known gap. The storage layout is §7, and the decision behind it is ADR-E18 (`design/DECISIONS.md`).

## 1. Shape

One umbrella project, `vf`, with 21 apps under `apps/` (ADR-E01, amended 2026-12-04). Each app is a boundary. `vf` is the escript entry point and the only app that defines an OTP application (ADR-E16). Every other app is a library.

Apps are placed by depth: the length of the longest chain of runtime dependencies below an app, and 0 for an app with none. Every runtime dependency points to an app of lower depth, so the graph has no cycles.

```
depth 6  vf
depth 5  vf_cli            vf_composite
depth 4  vf_commit         vf_flow          vf_release
depth 3  vf_delivery       vf_pipeline      vf_quality
depth 2  vf_config         vf_repo
depth 1  vf_git            vf_ledger        vf_sign     vf_spool     vf_test_mock     vf_waka
depth 0  vf_interface      vf_schema        vf_changelog
```

`vf_testrepo` is not in the diagram: it has no runtime dependency, and it is a test-only dependency of 17 apps (below).

The edges below are the dependencies in each app's `mix.exs`. Test-only dependencies are in brackets.

- `vf` → vf_cli, vf_commit, vf_composite, vf_delivery, vf_flow, vf_git, vf_ledger, vf_pipeline, vf_quality, vf_release, vf_schema, vf_spool [vf_test_mock, vf_testrepo]
- `vf_changelog` → none [vf_testrepo]
- `vf_cli` → vf_commit, vf_config, vf_git, vf_interface, vf_pipeline, vf_repo [vf_testrepo]
- `vf_commit` → vf_config, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_quality, vf_schema, vf_sign [vf_testrepo]
- `vf_composite` → vf_config, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_quality, vf_schema [vf_testrepo]
- `vf_config` → vf_git, vf_interface [vf_testrepo]
- `vf_delivery` → vf_config, vf_interface, vf_schema, vf_spool [vf_testrepo]
- `vf_flow` → vf_config, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_repo, vf_schema [vf_test_mock, vf_testrepo]
- `vf_git` → vf_interface, and the vendored `git_wrapper_ex` (a path dependency, not an app) [vf_testrepo]
- `vf_interface`, `vf_schema`, `vf_testrepo` → none
- `vf_ledger` → vf_interface, vf_schema [vf_git, vf_testrepo]
- `vf_pipeline` → vf_config, vf_git, vf_interface, vf_schema [vf_testrepo]
- `vf_quality` → vf_config, vf_git, vf_interface [vf_testrepo]
- `vf_release` → vf_config, vf_git, vf_interface, vf_pipeline, vf_repo [vf_test_mock, vf_testrepo]
- `vf_repo` → vf_git, vf_interface [vf_test_mock, vf_testrepo]
- `vf_sign` → vf_interface [vf_git, vf_testrepo]
- `vf_spool` → vf_schema [vf_testrepo]
- `vf_test_mock` → vf_interface
- `vf_waka` → vf_interface

`vf_testrepo` is a test-only dependency of 17 apps: all but `vf_interface`, `vf_test_mock` and `vf_waka`. `vf_test_mock` is a test-only dependency of `vf`, `vf_flow`, `vf_release` and `vf_repo`.

The graph is acyclic on these files, which was checked by reading them on 2026-12-04. No recipe in the `justfile` and no step in `.github/workflows/ci.yml` runs `mix xref graph --format cycles`. `vf_changelog` and `vf_waka` have no dependent app, so no command reaches them in this build (§2, §10).

## 2. App mapping

| Elixir app     | Responsibility                                                                                                                                                                                                                | Runtime processes                                |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| `vf`           | The escript entry point (`Vf.Main`), the help text (`Vf.Help`) and the OTP application `Vf.Application`. It routes each command to the app that owns it (§6).                                                                 | `Vf.Run.Supervisor` and its three children (§4)  |
| `vf_changelog` | Changelog entries and the semver bump of a release, as a library. No app depends on it, so no command calls it.                                                                                                               | none                                             |
| `vf_cli`       | A library for `doctor`, `overview`, `shell-init`, `completion`, `worktree`, `add`, `unstage`, `git` (the pass-through, which refuses `push`), `debug event`, `policy list`, `policy get` and `tag --check`.                   | none                                             |
| `vf_commit`    | `vf commit`: the commit action, the commit-message agent runner and the confirm function. The agents agy, claude and codex are stubs.                                                                                         | none                                             |
| `vf_composite` | `vf rebase`, `vf update` and `vf sync`: the step plans of a composite run, whose state file is in the git directory (§7.2).                                                                                                   | none                                             |
| `vf_config`    | Policy: the layers, the base-tip rule, the repository and user policy files, `.env`, the `VF_` runtime variables, the sinks declared in the user file and the list of commit-message agents (`Vf.Config.Key.known_agents/0`). | none                                             |
| `vf_delivery`  | `vf flush`, the sink state, the flush lock, the flush kick (§6, step 6) and the file sinks `otlp` and `transporter`.                                                                                                          | none (the kick starts a detached OS process, §4) |
| `vf_flow`      | The flow verbs `init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote` and `integrate`, and the branch model in the `gitflow.*` keys (§7.2).                                                                 | none                                             |
| `vf_git`       | Git: `Vf.Git.Wrapper` over the vendored `git_wrapper_ex` (ADR-E17), `Vf.Git` for the other apps, and `Vf.Exec`, the process runner.                                                                                           | `Vf.Exec.Supervisor` tasks, one for each process |
| `vf_interface` | The behaviours and their types, shared by the apps: `Vf.Git.Backend`, `Vf.Pipeline.Action`, `Vf.Delivery.Sink`, `Vf.Commit.Agent`, `Vf.Forge` and `Vf.Transport` (§3). No processes and no runtime dependencies.              | none                                             |
| `vf_ledger`    | Attestations: one note per attested commit in `refs/notes/vibeflow`, and the staged notes that move with a branch (§7.2).                                                                                                     | none                                             |
| `vf_pipeline`  | The one entry point of a command run, `Vf.Pipeline.run/3`: resolve, preflight, act, record and kick (§6).                                                                                                                     | none                                             |
| `vf_quality`   | `vf test`: the check and test recipes of the repository's `justfile`, run through `Vf.Exec`.                                                                                                                                  | none                                             |
| `vf_release`   | `vf publish TAG`: the upload of `dist/` to the forge release of a tag, through `Vf.Forge`.                                                                                                                                    | none                                             |
| `vf_repo`      | Forge access: `Vf.Forge.Registry`, the api transport `Vf.Forge.Api`, the wrapper transport `Vf.Forge.Wrapper` and the adapters (§3). GitHub is built over the api transport; Gitea, Forgejo and GitLab are stubs.             | none                                             |
| `vf_schema`    | The wire contract: the event envelope and its payload kinds, UUIDv7, and the spool's schema migrations.                                                                                                                       | none                                             |
| `vf_sign`      | Signed commits for `vf commit`: the `-S` flag, with git doing the signing.                                                                                                                                                    | none                                             |
| `vf_spool`     | The spool: batch frames in `spool/segments/events.ndjson`, the writer lock, and the path of the state directory (§7.1).                                                                                                       | none                                             |
| `vf_test_mock` | Test-only doubles: `Vf.TestMock.FakeTransporter` and `Vf.TestMock.FakeGitHub`.                                                                                                                                                | none                                             |
| `vf_testrepo`  | Test-only: `Vf.TestRepo`, a template git repository that is copied for each test, and `Vf.TestRepo.Tmp`, temporary paths.                                                                                                     | none                                             |
| `vf_waka`      | A stub: `Vf.Transport.Exec` refuses every batch as not available. The waka builder is not built (§10).                                                                                                                        | none                                             |

The names of apps in earlier plans that have no directory under `apps/` are `vf_branch`, `vf_reconcile` and `vf_telemetry`. They are not in this build (§10).

## 3. Behaviours

| Spec                      | Elixir behaviour                                                 | Defined in     | Implementations                                                                                                                                                                                      |
| ------------------------- | ---------------------------------------------------------------- | -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `GitRepo` (C15)           | `Vf.Git.Backend`                                                 | `vf_interface` | `Vf.Git.Wrapper` (built, `vf_git`); `Vf.Git.CLI` (stub, `vf_git`). git2 is dropped.                                                                                                                  |
| `Sink` (C05)              | `Vf.Delivery.Sink`                                               | `vf_interface` | `Vf.Delivery.OTLPFile` and `Vf.Delivery.TransporterFile` (`vf_delivery`); `Vf.Delivery.FakeSink` (test support, `vf_delivery`).                                                                      |
| `Action` (C06)            | `Vf.Pipeline.Action`                                             | `vf_interface` | Each command module the entry routes, read-only and state-changing alike, in `vf_cli`, `vf_commit`, `vf_composite`, `vf_delivery`, `vf_flow`, `vf_quality` and `vf_release`.                         |
| `AgentRunner` (C18)       | `Vf.Commit.Agent`                                                | `vf_interface` | `Vf.Commit.Agent.Fake` (built); `Vf.Commit.Agent.Agy`, `.Claude` and `.Codex` (stubs, through `Vf.Commit.Stub`). `Vf.Commit.Agent.Exec` is the process runner the agents use, not an implementation. |
| `Forge` (C16)             | `Vf.Forge`                                                       | `vf_interface` | `Vf.Forge.GitHub` (built over the api transport, `vf_repo`); `Vf.Forge.Gitea`, `Vf.Forge.Forgejo` and `Vf.Forge.GitLab` (stubs). `Vf.TestMock.FakeGitHub` answers the GitHub endpoints in tests.     |
| `Transport` (C21)         | `Vf.Transport`                                                   | `vf_interface` | `Vf.Transport.Exec` (stub, `vf_waka`); `Vf.TestMock.FakeTransporter` (`vf_test_mock`, test only).                                                                                                    |
| `Confirm` (C19)           | a function value in the options (`Vf.Commit.Confirm.terminal/0`) | `vf_commit`    | The terminal prompt, and a function that answers no when standard input is not a terminal.                                                                                                           |
| `ProcessRunner` (C18/C08) | `Vf.Exec` (a module, not a behaviour)                            | `vf_git`       | One. `Vf.Git.Runner` sends every git process through it. The recipe runs of `vf_quality` and `vf_composite` and the agent runs of `vf_commit` call it directly (ADR-E17).                            |

Rule: a behaviour exists only where a second implementation exists or is planned in the specs. Otherwise it is a plain module. This keeps the code small and composable without a GenServer per concern.

Pure modules have no processes: schema, policy merge, git argument building, the trace builder, the gate rules and command parsing are functions. The waka builder, which the pipeline's `:waka` option names, is not built, so a run records no waka events (§10).

## 4. OTP supervision

The CLI is a short-lived process. There is no delivery daemon in this build. The flush kick starts a detached OS process, not a supervised child.

```
Vf.Application                     (the OTP application of vf, started by Vf.Main.main/1 for every invocation)
└── Vf.Run.Supervisor              (one_for_one, max_restarts: 0)
    ├── Vf.Interrupt               GenServer: the interrupt count and the cleanups of the run
    ├── Vf.Telemetry.Collector     GenServer: keeps the events it is given; nothing in this build records into it
    └── Vf.Exec.Supervisor         Task.Supervisor: one task for each operating-system process that Vf.Exec runs
```

- `max_restarts: 0`: a crash inside a run is a failed run. The run's exit code is decided by `Vf.Main`, never by a restart. A restart would replay a recorded side effect.
- `Vf.Interrupt` counts the interrupts of a run. The first returns `:interrupted`. The second runs the cleanups that the run registered (the spool close, in `Vf.Main`) and halts the VM with status 130. The pipeline reads the count before and after act (§6). No production code calls `Vf.Interrupt.interrupt/1`, so a signal does not reach a run in this build. The count stays at zero outside the tests.
- `Vf.Exec` is the one place that starts a git, recipe or agent process. Each call has a timeout (`:timeout`, 30 seconds by default), and a process that passes it is killed with SIGKILL. `Vf.Exec` does not read `Vf.Interrupt`, so an interrupt does not stop a process that `Vf.Exec` runs.
- The flush kick (`Vf.Delivery.Kick`) is the one process start outside `Vf.Exec`. It opens a port to `/bin/sh`, which runs `vf flush --background` under `nohup` and returns at once. The run does not wait for it, and it is not in the supervision tree.
- Processes exist only for state, time or concurrency. Everything else is a function.

## 5. Exit path

`Vf.Main.main/1` is the escript entry point. It starts the `vf` application, runs `Vf.Main.run/3` with the working directory and the environment, writes what that returned to standard output and standard error, and halts the VM with the exit code. `run/3` returns `{exit, stdout, stderr}` for the commands the entry answers itself: doctor, overview, shell-init, help, version, refusals and usage errors. The pipeline commands return the exit code alone, after printing their own output through `Vf.Pipeline`.

The exit codes in use are:

- 0: ok.
- 1: a failed check, a blocked action, or a failed recipe step.
- 2: a usage error, a refusal, or a failed git call in the `vf git` pass-through.
- 3: a stopped run.
- 75: the spool cannot be opened, or a record was lost after act.
- 127: a missing tool.
- 130: an interrupted run.

The flush kick never changes the exit code of the run that started it, because `Vf.Delivery.Kick.run/1` always returns `:ok`.

## 6. Data flow of a state-changing command

1. `Vf.Main.run/3` dispatches argv. `help`, `version`, and `-h` or `--help` after a command name are answered without running anything. `push`, `finish`, `policy set`, `policy add`, `policy unset` and `tag` other than `--check` are refused with exit 2 before the pipeline, so no spool opens and nothing is recorded. An unknown command exits 2.
2. `Vf.Main.run_pipeline/4` opens the writable spool for an action whose `mutation/0` is not nil. A spool that cannot be opened exits 75. The entry registers a cleanup with `Vf.Interrupt` that closes the spool, and passes the spool and the flush kick to the pipeline. A read-only action opens no spool.
3. Step 1 of `Vf.Pipeline.run/3` (resolve): it discovers the repository when the action needs one (exit 2 when there is none), loads the policy with `Vf.Config.load/3` (defaults, user file, repository file, `.env`, the git config and the runtime variables), and mints the command event id (UUIDv7). The action never changes that id.
4. Step 2 (preflight): the action's `preflight/1`. A refusal stops the run before any change, and nothing is recorded. Step 3 (reconcile slot): the `:reconcile` option, whose default is `:ok`.
5. Before act: an interrupt count above zero exits 130 with nothing recorded.
6. Step 4 (act): the action runs its git calls through `Vf.Git.Wrapper`, which runs every process through `Vf.Exec`, and its recipe calls through `Vf.Exec.run/3`. After act the interrupt count is read again. One interrupt records an `interrupted` command event and exits 130. Two or more exit 130 and record nothing.
7. Step 5 (record): `Vf.Pipeline.Record` builds the batch: the trace, the events the action emitted, the waka events (none in this build, §10), and the `command` event last. `Vf.Spool.write_batch/2` writes the batch as one frame with one `fsync` (§7.1). A failed write exits 75 and names the lost event. The change that act made stays.
8. Step 6 (kick): after a successful write, `Vf.Delivery.flush_kick/1` starts `vf flush --background` when due work exists and no flush holds the lock (§4). The kick does not change the exit code.
9. Step 7: the run exits with the code of act, of the interrupt, or of the failed record.

The actor of a run is `unknown` unless the caller passes `:actor`. `Vf.Spool.detect/1` implements the actor rule (the `--actor` flag, then `VF_ACTOR`, then the terminal), but no run calls it in this build. The entry reads no `-C` option: the working directory is the process's current directory. `.env` is read by `Vf.Config` in step 1, and it is never written.

Read-only commands (an action whose `mutation/0` is nil) write nothing at step 5. `Vf.Pipeline.Record` returns `:skipped`, so the spool gets neither a trace event nor a command event, and step 6 does not run. The trace is built in memory and dropped. `design/vf_pipeline.md` states the owner rule of 2026-11-27 that every command is traced, read-only commands included. The code does not write the trace of a read-only command. A read-only action can still write state through its own code: `vf flush` writes the sink state and the sink files, and the flush lock when it runs in the background, all outside git (ADR-E18).

## 7. Storage layout

vf keeps its state in two places. The repository's git directory holds what a repository shares: refs, notes, the local config and one composite run file. The state directory holds what one machine needs. Nothing is kept in a database. The decision is ADR-E18 (`design/DECISIONS.md`). This section gives the layout, the writers and the locks. Checked against the code on 2026-12-04 (`vf_spool`, `vf_schema`, `vf_delivery`, `vf_ledger`, `vf_composite`, `vf_config`, `vf_flow` and `Vf.Main`).

### 7.1 The state directory

The state directory is the first of these that is set. An empty variable counts as unset (`Vf.Main` and `Vf.Delivery` read the variables this way; `Vf.Spool.PathEnv` does the lookup):

1. `VF_STATE_DIR`;
2. `$XDG_STATE_HOME/vf`, or `%LOCALAPPDATA%\vf` on Windows;
3. `~/.local/state/vf`.

A command that writes needs the directory. Without one it exits 75 and names the variables to set. A read-only command opens no spool, so it runs without one.

| Path under the state directory | Written by                                      | Format                                                                                         | Lock and write rule                                                                                                  |
| ------------------------------ | ----------------------------------------------- | ---------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `spool/segments/events.ndjson` | `Vf.Spool.write_batch/2`                        | batch frames: a JSON array of the run's envelopes, then a marker `{"frame": n, "sha256": ...}` | appended, with one `fsync` per frame; a reader drops a torn tail and accepts a frame only when both lines match      |
| `spool/schema`                 | `Vf.Schema.Spool.migrate/1`                     | one decimal number and a newline: the migrations run so far                                    | replaced through `schema.tmp`, synced and renamed; a newer version is never written                                  |
| `spool/writer.lock`            | `Vf.Spool.open_spool/1`                         | empty file                                                                                     | created with `O_EXCL`, removed on close, never cleared automatically; while it exists a writer exits 75 and names it |
| `sink-state/<key>.json`        | `Vf.Delivery.State`                             | one JSON document per sink: the cursor, the claim lease and the breaker                        | replaced as a whole through a temporary file, synced and renamed                                                     |
| `sinks/<key>.<kind>.ndjson`    | the file sinks `otlp` and `transporter`         | one line per event                                                                             | appended as whole lines and synced before the sink acknowledges                                                      |
| `flush.lock`                   | `Vf.Delivery.Lock`, taken by a background flush | file                                                                                           | created with `O_EXCL`; a lock older than five minutes is stale and removed when found                                |
| `state/attested.json`          | `Vf.Ledger.Cache`                               | one JSON document: one row per attested commit, keyed by repository and commit                 | replaced as a whole; no lock; derived from the notes and never the source of truth, so `rebuild/2` makes it again    |

The `reconcile_state` migration (`Vf.Schema.Spool`) has no file yet, because `vf_reconcile` is not built.

### 7.2 The git directory

These paths are inside the repository. Git's own paths come from `git rev-parse --git-dir` and `--git-common-dir`.

| Item                                  | Where                                                 | Written by                                                                                  | Rule                                                                                                                                                                          |
| ------------------------------------- | ----------------------------------------------------- | ------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| branches, tags, worktrees and commits | `refs/heads/*`, `refs/tags/*`, the worktree list      | vf's ref transactions (`Vf.Git.Backend`)                                                    | a ref moves only if its old value still matches (`git update-ref --stdin`), otherwise the transaction is refused as `moved`; the reflog message is `vf: <command> <event id>` |
| attestations                          | `refs/notes/vibeflow`                                 | `Vf.Ledger`                                                                                 | one note per attested commit, one attestation per line; it moves with the branch in one transaction                                                                           |
| staged attestation                    | `refs/notes/vf-tmp/<event id>`                        | `Vf.Ledger.stage_note/2`                                                                    | deleted when its transaction lands, or by `discard/2` when it does not                                                                                                        |
| branch model and topic keys           | `gitflow.*` in the local config (`.git/config`)       | `vf init` (`Vf.Flow.FlowConfig`); `vf start`, `vf rename` and `vf delete` (`Vf.Flow.Store`) | read by the flow verbs; shared by every worktree                                                                                                                              |
| namespace                             | `vf.namespace` in the local config                    | `vf init --namespace`                                                                       | read by `Vf.Config`; the other `vf.*` keys are only read                                                                                                                      |
| worktree exclusion                    | `.wt/` in `info/exclude`                              | `vf init`                                                                                   | git's own exclude file                                                                                                                                                        |
| topic worktrees                       | `.wt/<branch>` (`gitflow.branch.<type>.worktreepath`) | `vf start`                                                                                  | removed with the topic by `vf delete`                                                                                                                                         |
| composite run                         | `vf-composite.json` in the common git directory       | `Vf.Composite.State`                                                                        | written as `vf-composite.json.tmp` and renamed; present only while a run is open; a file that does not decode is refused, never crashed on                                    |

### 7.3 Policy files (read only)

- **Repository.** `.vibeflow.json`, `.vf.json`, `.config/vibeflow.json` or `.config/vf.json`. Only one of these may exist, or the run is a precondition error (exit 2). The file is read from the working tree. In a linked worktree, or during a stopped rebase, whose branch has a `gitflow.branch.<branch>.base` key, it is read from the tip of that base branch (the base-tip rule, `Vf.Config.GitSource`).
- **User.** `vibeflow.json` or `vf.json` in `$XDG_CONFIG_HOME`, or in `~/.config` when that is unset or empty. Only one of the two names may exist, or the run is a precondition error. Policy reads only the object of the repository's namespace, and none is read when the repository has no namespace. The delivery sinks are read from the `sinks` array of every namespace object (`design/vf_config.md`, section 4).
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

- Each app has its own `test/` directory and its own `coveralls.json`. In this build every app's `minimum_coverage` is 100 (`apps/*/coveralls.json`), and the root `coveralls.json` sets 99, which no CI step reads. The coverage of each app is checked by running `mix coveralls` in that app (`.github/workflows/ci.yml`).
- `vf_testrepo` is a test-only path dependency of 17 apps (not `vf_interface`, `vf_test_mock` or `vf_waka`). It provides `Vf.TestRepo`, a template repository copied per test, and `Vf.TestRepo.Tmp`, temporary paths. `vf_test_mock` provides the transporter fake and the GitHub fake.
- Property-style tests use seeded draws, not StreamData. No app declares `stream_data` (ADR-E09).
- Golden fixtures are kept in the `test/fixtures` folders of `vf_config`, `vf_ledger`, `vf_schema` and `vf_spool`. A fixture that holds a hash is compared by structure and length, and byte for byte only when it holds no hash (`design/vf_config.md`, P-11, is the case of the policy fingerprint).
- CI (`.github/workflows/ci.yml`) runs on pull requests and pushes to `dev`. It checks the formatting, the Markdown formatting with dprint, compiles with warnings as errors, runs the umbrella tests, checks the coverage of each app, and runs credo, dialyzer and doctor. The `justfile` runs the same static gates locally (`just vf-check`) and the umbrella tests (`just vf-test`).
- The hermetic `TestEnv`, the `FakeGit` double and the end-to-end tests in `test/e2e/` are not built (§10).

## 10. Not built

Each item is something the code does not build or refuses. Where a plan is recorded, the item names it.

- **Apps and edges.** `vf_branch`, `vf_reconcile` and `vf_telemetry` have no directory under `apps/`. The edges that earlier diagrams drew to them, and `vf_pipeline` → `vf_waka` and `vf_delivery` → `vf_waka`, are in no `mix.exs`. The integrate action is in `vf_flow`, the reconcile slot is the `:reconcile` option of `Vf.Pipeline.run/3` (default `:ok`), and the collector is `Vf.Telemetry.Collector` in `vf`.
- **Waka.** The waka builder (C20) is not built. `vf_waka` holds only the stub transport `Vf.Transport.Exec`, which refuses every batch, so nothing is sent. The pipeline's `:waka` option defaults to no events (`apps/vf_pipeline/lib/vf/pipeline.ex`).
- **Forge adapters.** The CLI transport of the GitHub adapter. The Gitea, Forgejo and GitLab adapters, which refuse every call as not available. The `git2` git backend, which is dropped and not planned (§3).
- **Commit agents.** The agy, claude and codex agents, which are stubs. The pseudo-terminal mode (`needs_pty`) and stdin for an agent, which `Vf.Commit.Agent.Exec` refuses.
- **Transporter.** The live transporter. `Vf.Transport.Exec` refuses every batch.
- **Flush.** `Vf.Delivery.Flusher`, a supervised flush, is not built. The flush kick (§4) is the only background flush (ADR-E07, which the code cites and `design/DECISIONS.md` does not record).
- **Signals.** A signal that reaches `Vf.Interrupt`. Nothing calls `Vf.Interrupt.interrupt/1` outside the tests.
- **Telemetry export.** `Vf.Telemetry.Collector` keeps its events, and nothing records into it. No exporter is built.
- **Tags, policy and push.** `vf tag` creates no tags (`--check` only). `vf policy set`, `add` and `unset` are refused. `vf push` and `vf finish` are refused by design (ADR-E11).
- **Release bump.** The changelog entries and the bump rule are in `vf_changelog`, but no command calls it.
- **Storage.** Actor detection (`Vf.Spool.detect/1`) is not called by any run. Also in §7.5: the attested cache writer, spool compaction, the reconcile state file, the sink file lock and Windows paths.
- **Tests.** The hermetic `TestEnv`, the `FakeGit` double, and the end-to-end tests in `test/e2e/`, which does not exist.
- **Packaging.** §8 is not covered.

## Change history

These dated changes are kept for reference. Each one is described in the section it changed, so where a change and a section differ, the section is the current state.

- 2026-11-30: the apps for C10 to C13 were planned (ADR-E01). None of them is in `apps/`, so their edges are in §10.
- 2026-11-30: the base-tip rule and `vf doctor` were added. `vf_config` depends on `vf_git`, and `vf_cli` depends on `vf_config` and `vf_git`.
- 2026-12-01: `vf_semver` was added as an app. It was superseded on 2026-12-03 (ADR-E01).
- 2026-12-02: `vf_interface` was added and holds the behaviours of §3. `vf_config` depends on `vf_git` and `vf_interface` only. `vf_pipeline` depends on `vf_config`. `vf_release` owns the release phases and the forge upload. Coverage is set per project (`design/vf_config.md`; ADR-E09).
- 2026-12-02: the pipeline's preflight and the integrate and publish steps were planned in the design of 2026-12-02. Those steps are not checked against the code in this document, so they are not stated here.
- 2026-12-03: the app that defines `Vf.Application` is `vf` (ADR-E16). `vf_changelog` and `vf_test_mock` were added. `vf_semver` is not an app. `vf_ledger` depends on `vf_interface`, not `vf_git`. The forge implementations are in `vf_repo`, and the registry is `Vf.Forge.Registry`.
- 2026-12-03: a process rule, which the code does not enforce: each change writes its changelog entry in its own pull request, before merge.
- 2026-12-04: checked against the apps. The umbrella has 21 apps. §1 to §5 and §9 were corrected to the code. CI exists (`.github/workflows/ci.yml`), so the backlog item of 2026-12-03 is withdrawn. `Vf.Interrupt` is built but nothing raises it. GitHub is built over the api transport (ADR-E11).
