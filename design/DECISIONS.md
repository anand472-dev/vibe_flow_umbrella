# Decisions (excerpt)

Relevant to `vf_config` and `vf_interface`: ADR-E01, E02, E04, E05, E09, E11, E12, E13, E16 and E17. The other ADR-E records are not included. The text is copied unchanged, except the 2026-12-04 corrections to ADR-E01 (the app count and the test app's name), which are marked there.


## ADR-E01: one umbrella project with 17 apps, not 43 projects

**Context.** The Rust build splits 43 crates, each with its own version and test target. An Elixir project per crate would add 43 `../mix.exs` files and 43 compile units with no runtime benefit.

**Decision.** One umbrella, `vf`, with 17 apps grouped by layer (ARCHITECTURE §2; the four apps for C10 to C13 were added on 2026-11-30, and `vf_semver` on 2026-12-01 as its own app, not folded into `vf_schema`; on 2026-12-03 `vf_semver` was superseded: its semver computation is in `vf_changelog`). The count was 19 until the check of 2026-12-04, which found 17 directories under `apps/`: vf, vf_changelog, vf_cli, vf_commit, vf_config, vf_flow, vf_git, vf_interface, vf_ledger, vf_pipeline, vf_repo, vf_schema, vf_sign, vf_spool, vf_test_mock, vf_testrepo and vf_waka. An app is the boundary that a Rust crate was. The Rust crate names stay in the mapping table.

**Consequence.** Boundaries are enforced by `mix xref graph --format cycles` (no cycles) and by the test-only dependency on `vf_testrepo` (corrected from `vf_testsupport` on 2026-12-04), not by Cargo. Apps are tagged `<app>-v<version>` with the same `vf tag` rule as the Rust crates.


## ADR-E02: no runtime dependencies; the standard library only

**Context.** The owner asked for dev dependencies only. The Rust build's runtime dependencies (`serde_json`, `rusqlite`, `uuid`, `jiff`, `blake3`, `thiserror`) have stdlib equivalents or are replaced by ADR-E03 and ADR-E04.

**Decision.**

- JSON: the `JSON` module that ships with Elixir 1.18.
- UUIDv7: a small module over `:crypto.strong_rand_bytes/1` and `System.system_time/1`.
- Time: `DateTime` and `System`.
- Hashing: `:crypto` (SHA-256), see ADR-E04.
- Durability: `:file.sync/1` on an open file.
- Processes: `System.cmd/3` for short calls, `Port` for long-running ones.
- Logging: `Logger`.
- Git: the vendored `git_wrapper_ex` v0.7.0 (MIT, pinned, unmodified; ADR-E17). It is the only code in the build that is not stdlib.

**Consequence.** The BEAM start time is the largest risk to NFR-E7 (50 ms overhead). It is measured in milestone 1 with the release and the escript, and the result is recorded in this file.


## ADR-E04: hashing uses SHA-256, not BLAKE3

**Context.** The Rust build uses BLAKE3 for the machine id (`m:` plus 16 hex characters) and for policy and test fingerprints (`b3:<hex16>`, C03, C08). BLAKE3 is not in OTP. A pure-Elixir BLAKE3 would be stdlib-only but adds code that must itself reach 100% coverage and match the reference vectors.

**Decision.** Use SHA-256 from `:crypto` for this build. Every hash the build emits is prefixed `sha256:` instead of `b3:`, path hashes included (owner, 2026-11-30).

**Consequence.** Ids and fingerprints differ from the Rust build, so the two builds cannot deduplicate each other's events, and a fixture that contains a hash is compared by structure and length (REQUIREMENTS §4). Byte-for-byte parity holds only for fixtures without a hash.

**Owner decision (2026-11-30).** SHA-256 is accepted. No BLAKE3-compatible port is built.

**Width (agent decision, 2026-12-01, C03 Decision 4).** The digest is cut to 16 hex digits after the prefix, as the Rust build's `<hex16>` and C01's MachineId are. `Vf.Config.fingerprint/1` wrote 64 digits until then.


## ADR-E05: git backends are wrapper (MVP) and cli (stub); git2 is dropped

**Context.** ADR-0007 adds a `git2` backend beside the CLI, selected by `git.backend`. The Elixir equivalent of libgit2 is a NIF, which is a runtime dependency and conflicts with ADR-E02.

**Decision.** `Vf.Git.Backend` is the seam (see the amendment below). `git.backend` is read from policy as the Rust build reads it. A value other than `cli` (including `git2`) is an exit-2 error that names the key and says the backend is not available in this build. This is the loud failure of ADR-0007, not a silent fallback. `Vf.Git.Backend` keeps the seam for a later implementation.

**Consequence.** The parity tests for ADR-0007 (flip the key, same input, same result) cannot run here. They run once a second backend exists.

**Amended by ADR-E17.** `Vf.Git.Wrapper` now calls the vendored `git_wrapper_ex` rather than the git binary directly. The spawn-site, environment and kill consequences are in ADR-E17.

**Owner decision.** Confirm that a NIF-free build is acceptable, and whether a Port-based helper (a separate binary) would count as a second backend later.

**Amended (owner, 2026-11-30).** Two backends are named by `git.backend`: `wrapper` (the vendored git_wrapper_ex, the MVP backend, ADR-E17) and `cli` (the git binary directly, not in this build). The seam is `Vf.Git.Backend`; `Vf.Git.CLI` is the `cli` stub. `git2` is dropped.


## ADR-E09: quality tools

**Decision.**

- Lint: `credo --strict`. Types: `dialyxir`. Docs: the `ex_doc` executable, not a dependency (see the amendment below). Dev and test tools are `only: [:dev, :test]` with `runtime: false`.
- Coverage: superseded by the 2026-11-30 amendment below (`excoveralls`, threshold 99).
- Property tests: `stream_data`, test-only, optional, for the envelope, the policy merge and the batch frame.
- Owner decision (2026-11-30): `mox` (behaviour doubles), `assert_cmd` (CLI exit and output tests) and `insta` (snapshot tests) join the set, each `only: :test, runtime: false`.

**Consequence.** The dev and test environment has seven packages (`credo`, `dialyxir`, `excoveralls`, `doctor`, `stream_data`, `mox`, `assert_cmd`, `insta`, with `ex_doc` run as an executable). Nothing ships with them.

**Amendment (2026-11-30, requested by the owner).**

- Tools: `credo` (`Refactor.CyclomaticComplexity` `max_complexity: 9`), `dialyxir`, `excoveralls` (`minimum_coverage: 99` in the root `coveralls.json`; `config/config.exs` points every app at that file, and the two apps with code, `vf_git` and `vf_cli`, declare it with `test_coverage: [tool: ExCoveralls]`; empty apps get it when they get code), and `doctor` (`umbrella: true`, 100% `@doc` and `@moduledoc`). `.doctor.exs` is written by hand because `mix doctor.gen.config` crashes on Elixir 1.20 with doctor 0.23.0. Each is `only: [:dev, :test], runtime: false`.
- `ex_doc` is not a dependency. `scripts/docs_app.sh` runs the `ex_doc` executable once per app, through `mix cmd`.
- Quality gate: `mix quality` runs `compile --warnings-as-errors`, `format --check-formatted`, `credo --strict`, `dialyzer`, `doctor`, `coveralls` (per app, via `scripts/coverage_report.sh`) and `docs`, in the test env.
- Deviations from the request as written: `excoveralls (~> 99)` was read as a coverage threshold of 99, since no hex release is 99.x. `Vf.Exec` has one racy clause excluded from coverage with `coveralls-ignore-start`/`stop`: the port's data message that can arrive after a timeout kill.


## ADR-E11: first milestone scope

**Decision.** The first milestone builds what the Rust build has built: `init`, `clone`, `start`, `add`, `unstage`, `commit` (with the exec and fake agents), `test`, `status`, `log`, `sync`, `promote`, `delete`, `integrate`, `overview`, `publish`, `rebase`, `rename`, `update`, `worktree`, `doctor`, `debug`, `flush`, `shell-init`, `completion`, `policy`, `version`, `tag`, `help`, and the `git` pass-through. `push` and `finish` refuse "not available yet", as in the Rust build. Planned adapters (forge, agy/claude/codex agents, the WakaTime live path) are stubs that exit 2, per ARCHITECTURE §2. **Amended 2026-11-30:** the pseudo-terminal mode (EX-9 and the agy path) and the forge API transports are deferred. Their seams stay in the specs; their tests do not run in milestone 1.


## ADR-E12: naming

**Decision.** The umbrella is `vf`. Apps are `vf_*` and modules are `Vf.*`. The binary is `vf`, as in the Rust build. Rust crate names appear only in the mapping table and in the spec references.

**Exception (2026-12-04): policy file names.** The policy files keep the vibeflow names for writing: `vibeflow.json` in the user config directory, and `.vibeflow.json` or `.config/vibeflow.json` in the repository. vf also reads the vf names, `vf.json`, `.vf.json` and `.config/vf.json`, because users already have files under the vibeflow names, and a user who renames a file to the vf name must still be read.

**Exception (2026-12-04): git notes ref.** The git notes ref `refs/notes/vibeflow` is kept, not renamed, because renaming it would make the existing attestations unreadable.


## ADR-E13: policy files are JSON, not TOML

**Context.** The Rust build reads policy from TOML: the user file, and the repository files `.vibeflow.toml` and `.config/vibeflow.toml` (C03). The standard library has no TOML parser. The handovers for `vf_config`, `vf_policy` and `vf_tag` list the `toml` Hex package, which NFR-E12 forbids at runtime. Elixir 1.18 ships the `JSON` module (ADR-E02).

**Decision.** Owner decision (2026-11-30): policy files are JSON in this build.

- Repository policy: `.vibeflow.json` or `.config/vibeflow.json`. Both present is still a precondition error (exit 2).
- User file: JSON, in the location it has today.
- Tables become objects. `[acme.commit]` becomes `{"acme": {"commit": {...}}}`. `[[<ns>.sinks]]` becomes a `sinks` array under the namespace object. `locked = [...]` becomes `"locked": [...]`.
- Keys, defaults, layer order and merge rules are unchanged.

**Consequence.** The Rust build's TOML policy files are not read by this build. A user who runs both builds keeps two policy files or converts one. The policy-merge fixture (REQUIREMENTS §4) takes JSON inputs and keeps the same expected output. The handovers that list `toml` need regenerating with the owner's dependency generator.


## ADR-E16: only the app that owns `Vf.Application` is a supervised OTP application

**Context.** `mix new` generates a plain library. `mix new --sup` also adds `mod:` to `mix.exs` and an Application module that starts a supervisor. ARCHITECTURE §4 has one supervision tree: `Vf.Application`, started by `vf_cli` for every invocation, with `Vf.Run.Supervisor` below it. `Vf.Exec.Supervisor` is a child of that run supervisor, not a root of its own. The exec specs run real OS processes through `Vf.Exec` in ExUnit (EX-1 to EX-3), so `vf_git`'s tests need a running `Task.Supervisor` without the CLI's tree.

**Decision.** Only the app that defines `Vf.Application` is generated with `mix new --sup`. Every other app is a plain `mix new`, including `vf_git`, which holds `Vf.Exec`. `vf_git`'s test helper starts `Vf.Exec.Supervisor`. **Owner decision (2026-12-03):** the app that defines `Vf.Application` is `vf`. `vf` is the escript entry point (ADR-E08) and depends on `vf_cli`, which is a library. ARCHITECTURE §4 named `vf_cli`, and that is superseded.

**Consequence.** `Vf.Exec.Supervisor` stays in the run tree, as ARCHITECTURE §4 draws it. A library app's `mix.exs` has no `mod:`, so loading it starts no process. Its tests start only what they start themselves.


## ADR-E17: git runs through the vendored `git_wrapper_ex`, unmodified

**Context.** The owner chose the Elixir wrapper `git_wrapper_ex` (v0.7.0, MIT) for git instead of calling the git binary directly, and asked for it to be vendored and pinned. Its default runner needs the optional `forcola` package, a Rust native shim that conflicts with ADR-E02 and ADR-E05, so forcola is dropped. The wrapper also calls `System.cmd/3` directly in nine places (`branches.ex`, `remotes.ex`, `stashes.ex`), outside its runner. The owner asked that the wrapper not be patched.

**Decision.**

- Vendored at `vendor/git_wrapper_ex`: upstream `v0.7.0`, commit `7fbd2d9c7c84c80be6b562519854eada2b32f72f`, copied unmodified. `vendor/git_wrapper_ex/VENDOR.md` records the pin and the checks.
- The wrapper is a black box. Its runner is `Vf.Git.Runner`, which runs every git process through `Vf.Exec`, so forcola is never loaded.
- `vf_git` is the only app that calls the wrapper, and only through `Vf.Git.Wrapper`. Calls run one at a time from the run process, with no Task or GenServer fan-out into the wrapper. Other apps call `Vf.Git`.

**Consequence.** The owner accepted gaps 1 to 4 on 2026-11-30. `Vf.Exec` now runs the calls that go through the runner, which closes gaps 2 to 4 for those calls; gap 1 stands. The four rules, as they now apply:

1. **NFR-E4 (one spawn site).** The wrapper spawns git itself. The guard test must exempt `vendor/git_wrapper_ex`, and only that path.
2. **ADR-E15 (cleared environment).** Closed for runner-routed calls: `Vf.Exec` clears the environment. The nine direct `System.cmd` sites still inherit the parent's variables.
3. **ADR-E06 (children are killed on interrupt or run end).** Closed for the git process on timeout: `Vf.Exec` sends SIGKILL. Not closed: hooks, ssh and credential helpers that git started can survive, and interrupts do not reach git calls because `Vf.Interrupt` is not built. **Deferred (owner, 2026-12-03)** until a caller runs a child process that can survive; reopen then.
4. **`Vf.Exec` timeouts and interrupts.** Timeouts apply to runner-routed calls. Interrupts do not, until `Vf.Interrupt` exists.

The nine direct `System.cmd` sites in `branches.ex`, `remotes.ex` and `stashes.ex` bypass the runner, so `Vf.Git.Wrapper` does not expose them.

**Forcola later.** Add `forcola` as a dependency of `vf_git` and set `runner: :forcola`. The wrapper already loads its forcola runner when `Forcola` is present. That replaces `Vf.Exec` for those calls, and it needs an amendment to ADR-E02 and ADR-E05 for its native shim.

Upgrades replace the vendored directory and re-run the checks in `VENDOR.md`.

**Synced.** ARCHITECTURE §2 and §3, C15, C02, C03 and REQUIREMENTS now describe the wrapper design.


## Notes on this excerpt

- ADR-E01 counted 19 apps, which was wrong (corrected 2026-12-04). The umbrella has 17 under `apps/`, and `vf_interface` is one of them, so the earlier note that it made 20 does not hold.
- ADR-E05's Decision line says a value other than `cli` is an error. Its amendment (owner, 2026-11-30) accepts `wrapper` and `cli`, and the amended line governs.
- ADR-E09's amendment sets `minimum_coverage: 99` in the tooling. On 2026-12-02 the owner set coverage thresholds per project, with defaults of 99, 0 and 0 (lines, functions, branches) and typical values of 99, 99 and 98. This supersedes the 100% target stated elsewhere.
- ADR-0004 and ADR-0007 are cited by the specs but are not in this excerpt. They are Rust-build decisions.
- ADR-E05 (2026-12-02): the vendored git wrapper may serve the git-level forge calls when `forge.transport` is `wrapper`. Every other forge call needs an explicit override. Nothing falls back silently.
- ADR-E11 (2026-12-02): the forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build. Each exits 2 with not-available.
- ADR-E13 (2026-12-02): the release target, the branch-flow keys and the forge transport overrides are JSON policy keys. A per-command override is a literal dotted key, because a key that holds a value cannot also be an object.
- ADR-E17 (2026-12-02): the vendored wrapper serves only the git-level forge calls. Release, asset, review and merge calls go through the forge's own tools or its API.
