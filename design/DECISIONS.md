# Decisions

Records of the Elixir build's decisions. This file holds ADR-E01, E02, E09, E11, E12, E16, E17 and E18. ADR-E05 and E07 are cited by the code and by `vendor/git_wrapper_ex/VENDOR.md`, but have no record here (see Notes). § numbers point at ARCHITECTURE.md.

## ADR-E01: one umbrella project with 17 apps, not 43 projects

**Context.** The design splits the work into 43 units, each with its own version and test target. An Elixir project per unit would add 43 `../mix.exs` files and 43 compile units with no runtime benefit.

**Decision.** One umbrella, `vf`, with 17 apps grouped by layer (ARCHITECTURE §2; the four apps for C10 to C13 were added on 2026-11-30, and `vf_semver` on 2026-12-01 as its own app, not folded into `vf_schema`; on 2026-12-03 `vf_semver` was superseded: its semver computation is in `vf_changelog`). The 17 directories under `apps/` are: vf, vf_changelog, vf_cli, vf_commit, vf_config, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka.

**Consequence.** Boundaries are enforced by `mix xref graph --format cycles` (no cycles) and by the test-only dependency on `vf_testrepo`, not by a second build tool. Apps are tagged `<app>-v<version>` by the `vf tag` rule.

**Amended 2026-12-04.** The count is 21, not 17. The directories under `apps/` are vf, vf_changelog, vf_cli, vf_commit, vf_composite, vf_config, vf_delivery, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_quality, vf_release, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka. The 17-app list above is superseded, and so are the edges that ARCHITECTURE §1 drew for apps with no directory. No recipe in the `justfile` and no step in `.github/workflows/ci.yml` runs `mix xref graph --format cycles`, so the boundary check is a reading of the `mix.exs` files, not a gate. `vf tag --check` checks the `<app>-v<version>` tags; `vf tag` creates none in this build.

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

**Amended 2026-12-04.** The Processes bullet is not followed as written. `Vf.Exec` (ADR-E17) starts every git, recipe and agent process with `Port.open/2` (`apps/vf_git/lib/vf/exec.ex:53`), short or long, inside a task of `Vf.Exec.Supervisor`. `System.cmd/3` is used only by `Vf.Exec`, to send SIGKILL (`apps/vf_git/lib/vf/exec.ex:75`). The flush kick (`apps/vf_delivery/lib/vf/delivery/kick.ex`) opens its own port to `/bin/sh`. The other bullets hold: `JSON`, `:crypto`, `:file.sync/1` (`apps/vf_spool/lib/vf/spool.ex`) and the UUIDv7 module (`apps/vf_schema/lib/vf/schema/uuid.ex`). The start-time measurement that this consequence asks for is not recorded in this file.

## ADR-E09: quality tools

**Decision.**

- Lint: `credo --strict`. Types: `dialyxir`. Docs: the `ex_doc` executable, not a dependency (see the amendment below). Dev and test tools are `only: [:dev, :test]` with `runtime: false`.
- Coverage: superseded by the 2026-11-30 amendment below (`excoveralls`, threshold 99).
- Property tests: `stream_data`, test-only, optional, for the envelope, the policy merge and the batch frame.
- Owner decision (2026-11-30): `mox` (behaviour doubles), `assert_cmd` (CLI exit and output tests) and `insta` (snapshot tests) join the set, each `only: :test, runtime: false`.

**Consequence.** The dev and test environment has eight packages (`credo`, `dialyxir`, `excoveralls`, `doctor`, `stream_data`, `mox`, `assert_cmd`, `insta`, with `ex_doc` run as an executable). Nothing ships with them.

**Amendment (2026-11-30, requested by the owner).**

- Tools: `credo` (`Refactor.CyclomaticComplexity` `max_complexity: 9`), `dialyxir`, `excoveralls` (`minimum_coverage: 99` in the root `coveralls.json`; `config/config.exs` points every app at that file, and the two apps with code, `vf_git` and `vf_cli`, declare it with `test_coverage: [tool: ExCoveralls]`; empty apps get it when they get code), and `doctor` (`umbrella: true`, 100% `@doc` and `@moduledoc`). `.doctor.exs` is written by hand because `mix doctor.gen.config` crashes on Elixir 1.20 with doctor 0.23.0. Each is `only: [:dev, :test], runtime: false`.
- `ex_doc` is not a dependency. `scripts/sdk.exs` runs the `ex_doc` executable once over the whole umbrella, through `just sdk`.
- Quality gate: `just vf-check` runs `dprint check` (Markdown), `format --check-formatted`, `compile --warnings-as-errors`, `credo --strict`, `dialyzer` and `doctor`. `just vf-test` runs the umbrella tests in the test env. Coverage is checked per app with `mix coveralls` (100%).
- Deviations from the request as written: `excoveralls (~> 99)` was read as a coverage threshold of 99, since no hex release is 99.x. `Vf.Exec` has one racy clause excluded from coverage with `coveralls-ignore-start`/`stop`: the port's data message that can arrive after a timeout kill.

**Amended 2026-12-04 (checked against the repository).**

- Packages. The root `mix.exs` declares four dev and test packages: `credo`, `dialyxir`, `excoveralls` and `doctor` (lines 34 to 40). `mox`, `assert_cmd`, `insta` and `stream_data` are neither declared nor in `mix.lock`, and no test uses `Mox`, `AssertCmd` or `Insta`. The property-style tests use seeded draws instead of StreamData (`apps/vf_schema/test/vf/schema_test.exs`, `apps/vf_spool/test/vf/spool/spool_test.exs`). The Consequence's count of eight packages is therefore four.
- Credo. No `.credo.exs` exists in the repository, so the `max_complexity: 9` setting of the amendment is in no file.
- Coverage. `config/config.exs` contains only `import Config`, so it does not point the apps at the root `coveralls.json`. Each app has its own `coveralls.json` with `minimum_coverage` 100, which CI checks (`.github/workflows/ci.yml`). The root file sets 99, and no CI step reads it. All 21 apps declare `test_coverage: [tool: ExCoveralls]`, not only `vf_git` and `vf_cli`.

## ADR-E11: first milestone scope

**Decision.** The first milestone builds: `init`, `clone`, `start`, `add`, `unstage`, `commit` (with the exec and fake agents), `test`, `status`, `log`, `sync`, `promote`, `delete`, `integrate`, `overview`, `publish`, `rebase`, `rename`, `update`, `worktree`, `doctor`, `debug`, `flush`, `shell-init`, `completion`, `policy`, `version`, `tag`, `help`, and the `git` pass-through. `push` and `finish` refuse "not available yet". Planned adapters (forge, agy/claude/codex agents, the WakaTime live path) are stubs that exit 2, per ARCHITECTURE §2. **Amended 2026-11-30:** the pseudo-terminal mode (the agy path) and the forge API transports are deferred. Their seams stay in the specs; their tests do not run in milestone 1.

**Amended 2026-12-04 (checked against the code).**

- Scope. `tag` builds `tag --check`, and, amended 2026-12-05, `tag` with no argument creates the tags (`Vf.CLI.Tag.Create`). Any other form is refused (`Vf.CLI.Tag.refuse/1`, dispatched in `apps/vf/lib/vf/main.ex`). `policy` builds `list` and `get`; `set`, `add` and `unset` are refused as not built yet (`Vf.CLI.Policy.refuse/1`).
- Forge. The 2026-11-30 deferral of the forge API transports is not followed. The api transport (`apps/vf_repo/lib/vf/forge/api.ex`) and the GitHub adapter over it (`apps/vf_repo/lib/vf/forge/github.ex`) are built and tested, and `vf integrate` and `vf publish` register that adapter (`apps/vf_flow/lib/vf/flow/integrate.ex:141`, `apps/vf_release/lib/vf/release/publish.ex:166`). Its CLI transport is not built. Gitea, Forgejo and GitLab are stubs that refuse every call as not available.
- The agy path is still deferred. `Vf.Commit.Agent.Agy` is a stub, and `Vf.Commit.Agent.Exec` refuses a pseudo-terminal.

## ADR-E12: naming

**Decision.** The umbrella is `vf`. Apps are `vf_*` and modules are `Vf.*`. The binary is `vf`.

**Exception (2026-12-04): policy file names.** The policy files keep the vibeflow names for writing: `vibeflow.json` in the user config directory, and `.vibeflow.json` or `.config/vibeflow.json` in the repository. vf also reads the vf names, `vf.json`, `.vf.json` and `.config/vf.json`, because users already have files under the vibeflow names, and a user who renames a file to the vf name must still be read.

**Amended (2026-12-05): the writer.** `vf policy set`, `add` and `unset` write whichever one of the two user file names exists, `vibeflow.json` or `vf.json`, and create `vibeflow.json` when neither exists. When both exist they refuse with exit 2 and write nothing, as the reader refuses them. The reader still reads both names. The rest of this record stands.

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

1. **One spawn site.** The wrapper spawns git itself. The guard test must exempt `vendor/git_wrapper_ex`, and only that path. (2026-12-04: `apps/vf_git/test/vf/git/spawn_guard_test.exs` scans only `apps/vf_git/lib`, so the vendored code is outside it and no exemption is written.)
2. **Cleared environment.** Closed for runner-routed calls: `Vf.Exec` clears the environment. The nine direct `System.cmd` sites still inherit the parent's variables.
3. **Children are killed on interrupt or run end.** Closed for the git process on timeout: `Vf.Exec` sends SIGKILL. Not closed: hooks, ssh and credential helpers that git started can survive, and interrupts do not reach git calls because the interrupt flag is not built. **Deferred (owner, 2026-12-03)** until a caller runs a child process that can survive; reopen then. **Amended 2026-12-04:** the interrupt flag was built and removed the same day, so the reason given is no longer accurate; see item 4.
4. **`Vf.Exec` timeouts and interrupts.** Timeouts apply to runner-routed calls. Interrupts do not, until an interrupt flag exists. **Amended 2026-12-04:** the interrupt flag was built and removed the same day (ARCHITECTURE §4). No production code raises an interrupt, and `Vf.Exec` reads none (`apps/vf_git/lib/vf/exec.ex`). Interrupts still do not reach git calls, and the reason is no longer that the flag is missing.

The nine direct `System.cmd` sites in `branches.ex`, `remotes.ex` and `stashes.ex` bypass the runner, so `Vf.Git.Wrapper` does not expose them.

**Forcola later.** Add `forcola` as a dependency of `vf_git` and set `runner: :forcola`. The wrapper already loads its forcola runner when `Forcola` is present. That replaces `Vf.Exec` for those calls, and it needs an amendment to ADR-E02 for its native shim.

Upgrades replace the vendored directory and re-run the checks in `VENDOR.md`.

**Synced.** ARCHITECTURE §2 and §3, C15 and C03 now describe the wrapper design.

## ADR-E18: vf keeps its state in git and the git directory, with no database

**Status.** Accepted, 2026-12-04, as the store the built code uses. No owner decision is recorded for it.

**Context.** The state could sit in a database, in files under a state directory, or in git. The code keeps what a repository shares in git, and what one machine needs in a state directory outside git. The reasons it gives:

- Attestations are git notes. A staged note sits at `refs/notes/vf-tmp/<event id>`, and `Vf.Ledger.write_in_tx/3` moves the notes ref in the same ref transaction as the branch, so "the branch and the note move together" (I2, `Vf.Ledger`, with `Vf.Commit.Write` as the caller). The forge's notes are fetched with `+refs/notes/vibeflow:refs/notes/vibeflow`.
- The branch model is read from the `gitflow.*` keys of the local git config, which `vf init` and `vf start` write (`Vf.Flow.FlowConfig`). **Amended 2026-12-04:** `Vf.Flow.FlowConfig` writes these keys for `vf init` only; `vf start`, `vf rename` and `vf delete` write them through `Vf.Flow.Store`. `vf init` sets `core.logAllRefUpdates` to `always`, and each ref transaction carries the reflog message `vf: <command> <event id>` (`Vf.Pipeline.Reflog`).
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

- ADR-E09's amendment sets `minimum_coverage: 99` in the tooling. On 2026-12-02 the owner set coverage thresholds per project, with defaults of 99, 0 and 0 (lines, functions, branches) and typical values of 99, 99 and 98. This supersedes the single threshold of 99 above. **2026-12-04:** the code does not follow the per-project values. Each app's `coveralls.json` sets 100, which CI enforces (`.github/workflows/ci.yml`), and the values 99, 99 and 98 are not applied to this repository. The defaults 99, 0 and 0 are the policy keys `coverage.lines`, `coverage.functions` and `coverage.branches` in `apps/vf_config/lib/vf/config/key.ex`, which apply to user repositories.
- ADR-E11 (2026-12-02): the forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build. Each exits 2 with not-available. **2026-12-04:** the GitHub adapter is built over the api transport; see the amendment of ADR-E11 above.
- ADR-E17 (2026-12-02): the vendored wrapper serves only the git-level forge calls. Release, asset, review and merge calls go through the forge's own tools or its API.
- 2026-12-04: ADR-E05 and E07 are cited, and have no record here. E05 is cited in `vendor/git_wrapper_ex/VENDOR.md`. E07 is cited in `apps/vf_delivery/lib/vf/delivery/kick.ex` and `lock.ex`. Each needs a record here, and the text is for the owner to write.
