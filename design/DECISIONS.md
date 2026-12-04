# Decisions

Records of the Elixir build's decisions. This file holds ADR-E01, E02, E09, E11, E12, E16, E17 and E18. Its references resolve to records in this file, and § numbers point at ARCHITECTURE.md.

## ADR-E01: one umbrella project with 17 apps, not 43 projects

**Context.** The design splits the work into 43 units, each with its own version and test target. An Elixir project per unit would add 43 `../mix.exs` files and 43 compile units with no runtime benefit.

**Decision.** One umbrella, `vf`, with 17 apps grouped by layer (ARCHITECTURE §2; the four apps for C10 to C13 were added on 2026-11-30, and `vf_semver` on 2026-12-01 as its own app, not folded into `vf_schema`; on 2026-12-03 `vf_semver` was superseded: its semver computation is in `vf_changelog`). The 17 directories under `apps/` are: vf, vf_changelog, vf_cli, vf_commit, vf_config, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka.

**Consequence.** Boundaries are enforced by `mix xref graph --format cycles` (no cycles) and by the test-only dependency on `vf_testrepo`, not by a second build tool. Apps are tagged `<app>-v<version>` by the `vf tag` rule.

## ADR-E02: no runtime dependencies; the standard library only

**Context.** The owner asked for dev dependencies only. The runtime needs are met by the standard library, listed below, except git (ADR-E17).

**Decision.**

- JSON: the `JSON` module that ships with Elixir 1.18.
- UUIDv7: a small module over `:crypto.strong_rand_bytes/1` and `System.system_time/1`.
- Time: `DateTime` and `System`.
- Hashing: `:crypto` (SHA-256).
- Durability: `:file.sync/1` on an open file.
- Processes: `System.cmd/3` for short calls, `Port` for long-running ones.
- Logging: `Logger`.
- Git: the vendored `git_wrapper_ex` v0.7.0 (MIT, pinned, unmodified; ADR-E17). It is the only code in the build that is not stdlib.

**Consequence.** The BEAM start time is the largest risk to the 50 ms overhead target. It is measured in milestone 1 with the release and the escript, and the result is recorded in this file.

## ADR-E09: quality tools

**Decision.**

- Lint: `credo --strict`. Types: `dialyxir`. Docs: the `ex_doc` executable, not a dependency (see the amendment below). Dev and test tools are `only: [:dev, :test]` with `runtime: false`.
- Coverage: superseded by the 2026-11-30 amendment below (`excoveralls`, threshold 99).
- Property tests: `stream_data`, test-only, optional, for the envelope, the policy merge and the batch frame.
- Owner decision (2026-11-30): `mox` (behaviour doubles), `assert_cmd` (CLI exit and output tests) and `insta` (snapshot tests) join the set, each `only: :test, runtime: false`.

**Consequence.** The dev and test environment has eight packages (`credo`, `dialyxir`, `excoveralls`, `doctor`, `stream_data`, `mox`, `assert_cmd`, `insta`, with `ex_doc` run as an executable). Nothing ships with them.

**Amendment (2026-11-30, requested by the owner).**

- Tools: `credo` (`Refactor.CyclomaticComplexity` `max_complexity: 9`), `dialyxir`, `excoveralls` (`minimum_coverage: 99` in the root `coveralls.json`; `config/config.exs` points every app at that file, and the two apps with code, `vf_git` and `vf_cli`, declare it with `test_coverage: [tool: ExCoveralls]`; empty apps get it when they get code), and `doctor` (`umbrella: true`, 100% `@doc` and `@moduledoc`). `.doctor.exs` is written by hand because `mix doctor.gen.config` crashes on Elixir 1.20 with doctor 0.23.0. Each is `only: [:dev, :test], runtime: false`.
- `ex_doc` is not a dependency. `scripts/docs_app.sh` runs the `ex_doc` executable once per app, through `mix cmd`.
- Quality gate: `just vf-check` runs `dprint check` (Markdown), `format --check-formatted`, `compile --warnings-as-errors`, `credo --strict`, `dialyzer` and `doctor`. `just vf-test` runs the umbrella tests in the test env. Coverage is checked per app with `mix coveralls` (100%).
- Deviations from the request as written: `excoveralls (~> 99)` was read as a coverage threshold of 99, since no hex release is 99.x. `Vf.Exec` has one racy clause excluded from coverage with `coveralls-ignore-start`/`stop`: the port's data message that can arrive after a timeout kill.

## ADR-E11: first milestone scope

**Decision.** The first milestone builds: `init`, `clone`, `start`, `add`, `unstage`, `commit` (with the exec and fake agents), `test`, `status`, `log`, `sync`, `promote`, `delete`, `integrate`, `overview`, `publish`, `rebase`, `rename`, `update`, `worktree`, `doctor`, `debug`, `flush`, `shell-init`, `completion`, `policy`, `version`, `tag`, `help`, and the `git` pass-through. `push` and `finish` refuse "not available yet". Planned adapters (forge, agy/claude/codex agents, the WakaTime live path) are stubs that exit 2, per ARCHITECTURE §2. **Amended 2026-11-30:** the pseudo-terminal mode (the agy path) and the forge API transports are deferred. Their seams stay in the specs; their tests do not run in milestone 1.

## ADR-E12: naming

**Decision.** The umbrella is `vf`. Apps are `vf_*` and modules are `Vf.*`. The binary is `vf`.

**Exception (2026-12-04): policy file names.** The policy files keep the vibeflow names for writing: `vibeflow.json` in the user config directory, and `.vibeflow.json` or `.config/vibeflow.json` in the repository. vf also reads the vf names, `vf.json`, `.vf.json` and `.config/vf.json`, because users already have files under the vibeflow names, and a user who renames a file to the vf name must still be read.

**Exception (2026-12-04): git notes ref.** The git notes ref `refs/notes/vibeflow` is kept, not renamed, because renaming it would make the existing attestations unreadable.

## ADR-E16: only the app that owns `Vf.Application` is a supervised OTP application

**Context.** `mix new` generates a plain library. `mix new --sup` also adds `mod:` to `mix.exs` and an Application module that starts a supervisor. ARCHITECTURE §4 has one supervision tree: `Vf.Application`, started by `vf_cli` for every invocation, with `Vf.Run.Supervisor` below it. `Vf.Exec.Supervisor` is a child of that run supervisor, not a root of its own. The exec specs run real OS processes through `Vf.Exec` in ExUnit, so `vf_git`'s tests need a running `Task.Supervisor` without the CLI's tree.

**Decision.** Only the app that defines `Vf.Application` is generated with `mix new --sup`. Every other app is a plain `mix new`, including `vf_git`, which holds `Vf.Exec`. `vf_git`'s test helper starts `Vf.Exec.Supervisor`. **Owner decision (2026-12-03):** the app that defines `Vf.Application` is `vf`. `vf` is the escript entry point and depends on `vf_cli`, which is a library. ARCHITECTURE §4 named `vf_cli`, and that is superseded.

**Consequence.** `Vf.Exec.Supervisor` stays in the run tree, as ARCHITECTURE §4 draws it. A library app's `mix.exs` has no `mod:`, so loading it starts no process. Its tests start only what they start themselves.

## ADR-E17: git runs through the vendored `git_wrapper_ex`, unmodified

**Context.** The owner chose the Elixir wrapper `git_wrapper_ex` (v0.7.0, MIT) for git instead of calling the git binary directly, and asked for it to be vendored and pinned. Its default runner needs the optional `forcola` package, a native shim that conflicts with ADR-E02, so forcola is dropped. The wrapper also calls `System.cmd/3` directly in nine places (`branches.ex`, `remotes.ex`, `stashes.ex`), outside its runner. The owner asked that the wrapper not be patched.

**Decision.**

- Vendored at `vendor/git_wrapper_ex`: upstream `v0.7.0`, commit `7fbd2d9c7c84c80be6b562519854eada2b32f72f`, copied unmodified. `vendor/git_wrapper_ex/VENDOR.md` records the pin and the checks.
- The wrapper is a black box. Its runner is `Vf.Git.Runner`, which runs every git process through `Vf.Exec`, so forcola is never loaded.
- `vf_git` is the only app that calls the wrapper, and only through `Vf.Git.Wrapper`. Calls run one at a time from the run process, with no Task or GenServer fan-out into the wrapper. Other apps call `Vf.Git`.

**Consequence.** The owner accepted the four gaps below on 2026-11-30. `Vf.Exec` now runs the calls that go through the runner, which closes gaps 2 to 4 for those calls; gap 1 stands. The four gaps, as they now apply:

1. **One spawn site.** The wrapper spawns git itself. The guard test must exempt `vendor/git_wrapper_ex`, and only that path.
2. **Cleared environment.** Closed for runner-routed calls: `Vf.Exec` clears the environment. The nine direct `System.cmd` sites still inherit the parent's variables.
3. **Children are killed on interrupt or run end.** Closed for the git process on timeout: `Vf.Exec` sends SIGKILL. Not closed: hooks, ssh and credential helpers that git started can survive, and interrupts do not reach git calls because `Vf.Interrupt` is not built. **Deferred (owner, 2026-12-03)** until a caller runs a child process that can survive; reopen then.
4. **`Vf.Exec` timeouts and interrupts.** Timeouts apply to runner-routed calls. Interrupts do not, until `Vf.Interrupt` exists.

The nine direct `System.cmd` sites in `branches.ex`, `remotes.ex` and `stashes.ex` bypass the runner, so `Vf.Git.Wrapper` does not expose them.

**Forcola later.** Add `forcola` as a dependency of `vf_git` and set `runner: :forcola`. The wrapper already loads its forcola runner when `Forcola` is present. That replaces `Vf.Exec` for those calls, and it needs an amendment to ADR-E02 for its native shim.

Upgrades replace the vendored directory and re-run the checks in `VENDOR.md`.

**Synced.** ARCHITECTURE §2 and §3, C15 and C03 now describe the wrapper design.

## ADR-E18: vf keeps its state in git and the git directory, with no database

**Status.** Accepted, 2026-12-04, as the store the built code uses. No owner decision is recorded for it.

**Context.** The state could sit in a database, in files under a state directory, or in git. The code keeps what a repository shares in git, and what one machine needs in a state directory outside git. The reasons it gives:

- Attestations are git notes. A staged note sits at `refs/notes/vf-tmp/<event id>`, and `Vf.Ledger.write_in_tx/3` moves the notes ref in the same ref transaction as the branch, so "the branch and the note move together" (I2, `Vf.Ledger`, with `Vf.Commit.Write` as the caller). The forge's notes are fetched with `+refs/notes/vibeflow:refs/notes/vibeflow`.
- The branch model is read from the `gitflow.*` keys of the local git config, which `vf init` and `vf start` write (`Vf.Flow.FlowConfig`). `vf init` sets `core.logAllRefUpdates` to `always`, and each ref transaction carries the reflog message `vf: <command> <event id>` (`Vf.Pipeline.Reflog`).
- The composite run state is `vf-composite.json` in the common git directory, "so every worktree of the repository sees the same run". It is "not in the user's config and not in the spool" (`Vf.Composite.State`).
- The spool is written as batch frames, and a frame is durable before the write returns (NFR-E8, `Vf.Spool.write_batch/2`). The writer lock is created with `O_EXCL`, so exactly one writer gets it. The code gives no other reason for keeping the spool out of git.

**Decision.** vf keeps its state in git: refs, notes and the git directory. It has no database. The notes ref keeps its name (ADR-E12). The state lives in these places (ARCHITECTURE §7 gives the layout, the writers and the locks):

- In git:
  - branches, tags, worktrees and commits: `refs/heads/*`, `refs/tags/*` and the worktree list, moved by vf's ref transactions;
  - attestations: `refs/notes/vibeflow`, one note per attested commit, one attestation per line (`Vf.Ledger`);
  - staged attestations: `refs/notes/vf-tmp/<event id>`, deleted when its write lands or is discarded;
  - the branch model and the topic keys: `gitflow.*` in the local config. `vf init --namespace` writes `vf.namespace` there; the other `vf.*` keys are read, not written;
  - the `.wt/` exclusion: `info/exclude` of the repository;
  - the composite run in progress: `vf-composite.json` in the common git directory, present only while a run is open.
- In the state directory, outside git: `VF_STATE_DIR`, else `XDG_STATE_HOME/vf`, else `~/.local/state/vf` (`LOCALAPPDATA\vf` on Windows):
  - the spool: `spool/segments/events.ndjson` and `spool/schema`;
  - the spool's writer lock: `spool/writer.lock`;
  - delivery state and output: `sink-state/<key>.json`, `sinks/<key>.<kind>.ndjson`, and the flush lock `flush.lock`;
  - the attested cache: `state/attested.json`, a derived index that `Vf.Ledger.Cache.rebuild/2` makes again from the notes. No command writes it yet.
- Outside git, elsewhere: the user policy file, `vibeflow.json` or `vf.json` in `$XDG_CONFIG_HOME` (or in `~/.config` when that is unset). The repository policy file, `.vibeflow.json`, `.vf.json`, `.config/vibeflow.json` or `.config/vf.json`, is read from the working tree, and under the base-tip rule from the tip of the base branch. vf never writes it.

The spool, the writer lock, the delivery state, the flush lock, the attested cache and the user policy file are not in git. The writer lock is never cleared automatically (`Vf.Spool`).

**Consequence.**

- A branch and its attestation move together or not at all. A refused note write is discarded, so no staging ref is left behind.
- What the repository shares (branches, notes, the composite run and the flow keys) is held by the repository, so every worktree of it sees the same state.
- The spool, the locks and the delivery state belong to one state directory. Fetching or pushing does not move them.
- No database: nothing needs a driver or a server, which ADR-E02 (no runtime dependencies) already requires. The only migrations are the spool's (`Vf.Schema.Spool`).
- A corrupt `vf-composite.json` is refused with its path, never crashed on. The message says to remove it from the git directory by hand.
- The attested cache is derived and never the source of truth (I5), so losing it loses no attestation.

## Notes

- ADR-E09's amendment sets `minimum_coverage: 99` in the tooling. On 2026-12-02 the owner set coverage thresholds per project, with defaults of 99, 0 and 0 (lines, functions, branches) and typical values of 99, 99 and 98 (vf_config D18). This supersedes the single threshold of 99 above.
- ADR-E11 (2026-12-02): the forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build. Each exits 2 with not-available.
- ADR-E17 (2026-12-02): the vendored wrapper serves only the git-level forge calls. Release, asset, review and merge calls go through the forge's own tools or its API.
