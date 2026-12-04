# vf

`vf` is a command-line tool for a git-flow workflow. It runs the flow verbs (`init`, `clone`, `start`, `add`, `log`, `delete`, `rename`, `promote` and others, see [Status](#status)) as pipeline actions. A pipeline run resolves the repository, runs the action, and records the run to a local spool: a trace event for every state-changing run (a read-only run writes nothing), and the events the action emits, written as one batch with one `fsync`. The spool lives in the state directory (`VF_STATE_DIR`, `XDG_STATE_HOME` or `HOME`; `LOCALAPPDATA` on Windows). `doctor`, `overview`, `shell-init`, `help` and `version` run outside the pipeline and write nothing to the spool.

## Status

Snapshot as of 2026-12-03, from the routes in `apps/vf/lib/vf/main.ex`.

- **Routed and built:** `doctor`, `overview`, `shell-init`, `help`, `version`, `init`, `clone`, `start`, `status`, `add`, `unstage`, `log`, `delete`, `rename`, `promote`, `worktree`, `completion`, `debug event`, `policy list`, `policy get`, `tag --check`.
- **Routed, refused in this build:** `git`. Its `cli` git backend is a stub, so `vf git` exits 2.
- **Refused as not built yet:** `policy set`, `policy add`, `policy unset`, and `tag` with anything other than `--check`.
- **Stubs** (exit 2, "not available in this build"): `commit`, `test`, `sync`, `integrate`, `publish`, `rebase`, `update`, `flush`.
- **Refused by design** (exit 2, "not available yet", ADR-E11): `push`, `finish`.

`vf status` shows the flow's branch model (`vf_flow`), and `vf overview` also shows the repository's branch, changes and upstream. `vf tag --check` checks the umbrella's versions, dependencies, lock and tags; creating tags is not built. `vf_changelog` has code, and no command calls it yet.

## Apps

| App | Role | Status |
|---|---|---|
| `vf` | The `vf` escript entry point (`Vf.Main`), and `Vf.Application`, the supervision tree of each run. | built |
| `vf_changelog` | Changelog entries, writing them to `CHANGELOG.md`, and the release version (highest bump applied to the latest tag). | built |
| `vf_cli` | The command modules behind `vf`: doctor, overview, add, unstage, git, worktree, completion, policy list and get, debug event, shell-init. | built |
| `vf_commit` | The `commit` action and the commit-message agents. The action and the fake and exec agents are built; the claude, agy and codex agents are stubs. | built, with stubs |
| `vf_config` | Policy for a repository: the layers, the base-tip rule, the `vf.*` keys, delivery sinks and `VF_` runtime variables. | built |
| `vf_flow` | The git-flow model and the flow verbs: init, clone, start, log, delete, rename, promote. | built |
| `vf_git` | The git backend behaviour, the `Vf.Git.Wrapper` over the vendored library, and the `cli` backend (stub). | built |
| `vf_interface` | Behaviours and shared types for the git backend, forge, commit agent, delivery sink, pipeline action and transporter. | built |
| `vf_ledger` | The attestation ledger: one git note per attested commit, and the attested cache. | built |
| `vf_pipeline` | `Vf.Pipeline.run/3`: run order, exit codes, the record step, the interrupt contract and sanitising. | built |
| `vf_repo` | Forge access: the adapter registry and the api and wrapper transports. The Gitea, Forgejo, GitHub and GitLab adapters are stubs. | built |
| `vf_schema` | The wire contract: the event envelope, payload kinds, actor, UUIDv7 ids and the spool schema. | built |
| `vf_sign` | Signed-commit flags for `commit-tree`, signer-failure tags and signature status. | built |
| `vf_spool` | The spool: writer lock and migration, read-only open, actor detection, one batch frame per write. | built |
| `vf_test_mock` | A fake transporter for tests (`Vf.TestMock.FakeTransporter`). | test-only |
| `vf_testrepo` | A template git repository for tests (`Vf.TestRepo`), copied per test. | test-only |
| `vf_waka` | The live transporter adapter (`Vf.Transport.Exec`), a stub that refuses every batch. | stub |

## Build and install

Every app requires Elixir `~> 1.20`. Fetch the dependencies first with `mix deps.get` from the root.

```sh
scripts/build_vf.sh          # builds the escript in apps/vf and prints the path of the binary
scripts/install_vf.sh [dir]  # builds, then copies vf to dir (default ~/.local/bin), replacing an older vf there
```

`build_vf.sh` sends mix's output to stderr, so the binary path is the only thing on stdout. The binary is `apps/vf/vf`, which `.gitignore` excludes.

## Tests and gates

`mix test` from the root runs the tests of every app. Each app has its own `coveralls.json`. The minimum coverage is 100 for every app.

The gates run from the root:

- `mix format --check-formatted`
- `mix compile --warnings-as-errors`
- `mix credo --strict`
- `mix dialyzer`
- `mix doctor`: every module has a `@moduledoc` and every public function a `@doc` (see `.doctor.exs`).

The `quality` alias in `mix.exs` runs `scripts/quality.exs`, which is not in the repository yet, so there is no single command for the gates. CI is planned, not yet set up. Until it is, the gates run on a developer's machine.

## Git flow

- `dev` is the integration branch. Topic branches (`feature`, `bugfix` and the other topic types in [design/vf_config.md](design/vf_config.md)) branch from `dev` and integrate into it.
- `master` moves only on a release.
- Changes land by pull request into `dev`, rebase-merged.
- Each change writes its entry under `## Unreleased` in `CHANGELOG.md`, in its own pull request, before merge. The entry format is in [docs/README.md](docs/README.md).

## Naming and design

Apps are `vf_*`, modules are `Vf.*`, and the binary is `vf` ([ADR-E12](design/DECISIONS.md)).

Design documents are in [design/](design/). The index of the design documents and of the `docs/` folder is [docs/README.md](docs/README.md).

## Vendored code

`vendor/git_wrapper_ex` holds the `git_wrapper_ex` library (MIT), copied unmodified from upstream tag `v0.7.0`, commit `7fbd2d9c7c84c80be6b562519854eada2b32f72f`. That tag and commit are the pin. [vendor/git_wrapper_ex/VENDOR.md](vendor/git_wrapper_ex/VENDOR.md) gives the checks and the upgrade steps. Only `vf_git` calls it, through `Vf.Git.Wrapper`. Its git processes run through `Vf.Git.Runner` and `Vf.Exec`, except the library's direct `System.cmd` calls in `branches.ex`, `remotes.ex` and `stashes.ex`, which bypass them. The optional `forcola` dependency is dropped ([ADR-E17](design/DECISIONS.md)).
