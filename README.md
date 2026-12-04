# vf

## Why vf exists

A git-flow workflow is a set of git steps that a team repeats by hand: it starts and finishes topic branches, keeps the long-running branches in step, runs the checks before a commit and publishes a release. Each step is easy to get slightly wrong, and nothing records which checks ran or what the repository looked like when a step ran.

`vf` turns each step into one command. Before it acts, the command checks the tools, the repository and the policy; then it does the git work and writes a record of the run to a local spool. A commit made with `vf commit` gets an attestation note once the quality gate has passed, so the check travels with the commit. The settings that govern the commands (the branch model, the checks, the delivery sinks) are read from policy files and git config, so a repository's commands read the same settings every time.

## What it is

`vf` is one command, built as an escript from an umbrella of 21 Elixir apps under `apps/`. Each app has its own README, linked below.

| App                                         | What it does                                                                                                                                                                | Status                                                  |
| ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------- |
| [vf](apps/vf/README.md)                     | The entry point: `Vf.Main` routes each command to the app that owns it, and `Vf.Application` starts the supervision tree of one run.                                        | Built                                                   |
| [vf_changelog](apps/vf_changelog/README.md) | Writes changelog entries and computes the release version from the highest bump.                                                                                            | Built as a library; no command calls it yet             |
| [vf_cli](apps/vf_cli/README.md)             | The commands behind `vf`: `doctor`, `overview`, `shell-init`, `add`, `unstage`, `git`, `worktree`, `completion`, `debug event`, `policy list` and `get`, and `tag --check`. | Built                                                   |
| [vf_commit](apps/vf_commit/README.md)       | The `commit` action and the commit-message agents.                                                                                                                          | Built; the claude, codex and agy agents are stubs       |
| [vf_composite](apps/vf_composite/README.md) | `rebase`, `update` and `sync`, as resumable runs that a conflict can stop.                                                                                                  | Built                                                   |
| [vf_config](apps/vf_config/README.md)       | The policy: its layers, its keys, its validation and its fingerprint.                                                                                                       | Built                                                   |
| [vf_delivery](apps/vf_delivery/README.md)   | Delivers spooled events to the file sinks, and `vf flush`.                                                                                                                  | Built for the file sinks                                |
| [vf_flow](apps/vf_flow/README.md)           | The branch model and the flow verbs: `init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote` and `integrate`.                                              | Built                                                   |
| [vf_git](apps/vf_git/README.md)             | The git backend behaviour, and the wrapper over the vendored `git_wrapper_ex`.                                                                                              | Built; the cli backend is a stub                        |
| [vf_interface](apps/vf_interface/README.md) | The behaviours, structs and types that the apps share. It has no code that runs.                                                                                            | Built, definitions only                                 |
| [vf_ledger](apps/vf_ledger/README.md)       | The attestation ledger: one git note per attested commit, and a cache of the notes.                                                                                         | Built                                                   |
| [vf_pipeline](apps/vf_pipeline/README.md)   | `Vf.Pipeline.run/3`: the run order, the exit codes and the record step.                                                                                                     | Built                                                   |
| [vf_quality](apps/vf_quality/README.md)     | `vf test`, which runs the check and test recipes of the repository's justfile.                                                                                              | Built                                                   |
| [vf_release](apps/vf_release/README.md)     | `vf publish`, which uploads the `dist/` files to the forge release of a tag.                                                                                                | Built for publish only                                  |
| [vf_repo](apps/vf_repo/README.md)           | Forge access: the transports and the adapter registry.                                                                                                                      | Built; the Gitea, Forgejo and GitLab adapters are stubs |
| [vf_schema](apps/vf_schema/README.md)       | The wire contract: the event envelope, the payload kinds, the ids and the spool schema.                                                                                     | Built                                                   |
| [vf_sign](apps/vf_sign/README.md)           | The signing flag of a commit, and the status of a commit's signature.                                                                                                       | Built                                                   |
| [vf_spool](apps/vf_spool/README.md)         | The spool: the directory of event batches, with its writer lock.                                                                                                            | Built                                                   |
| [vf_test_mock](apps/vf_test_mock/README.md) | Test-only fakes: a transporter and an in-memory GitHub.                                                                                                                     | Test only                                               |
| [vf_testrepo](apps/vf_testrepo/README.md)   | Test-only template git repositories.                                                                                                                                        | Test only                                               |
| [vf_waka](apps/vf_waka/README.md)           | The live transporter adapter, which refuses every batch.                                                                                                                    | Stub                                                    |

Every command that `vf help` lists is either run or refused with exit 2. `push` and `finish` are refused as not available yet. `policy set`, `policy add`, `policy unset`, and `tag` with anything other than `--check`, are refused as not built yet. These are stubs: the claude, codex and agy commit agents, the Gitea, Forgejo and GitLab forge adapters, the `cli` git backend, the `cli` forge transport and the live transporter.

## How it works

`vf` parses the command line and routes the command to the app that owns it. A state-changing command is a `Vf.Pipeline.Action`, and `Vf.Pipeline.run/3` runs it in order: preflight (the repository, the tools, the spool and the policy), then the action, then the record step. The record step writes the run's trace, the events the action emitted and the `command` event as one batch, with one `fsync`. A read-only command writes nothing to the spool. `doctor`, `overview`, `shell-init`, `help` and `version` run outside the pipeline. The spool is in the state directory: `VF_STATE_DIR`, else `XDG_STATE_HOME/vf`, else `~/.local/state/vf` (`LOCALAPPDATA` on Windows). The shape of the apps is in [design/ARCHITECTURE.md](design/ARCHITECTURE.md).

The main choices, and why:

- **An umbrella of Elixir apps.** Each app owns one contract (git access, policy, the wire schema, the forge, delivery), and the dependencies run one way, so an app can be tested on its own. The design's units were not made into separate projects, because that would add compile units with no runtime benefit (ADR-E01). The test-only apps never ship in the release.
- **Standard library only at runtime.** The JSON module, `:crypto` for hashes and `:file.sync/1` for durability cover what the runtime needs. The one other runtime code is the vendored git wrapper (ADR-E02, ADR-E17).
- **Git as the store.** The state that matters is in git: branches, commits, worktrees and the attestations, which are git notes under `refs/notes/vibeflow`. The notes stay with the commits they describe, and the ref keeps its name so that existing attestations stay readable (ADR-E12). A topic branch reads the repository policy file from the tip of its base branch ([design/vf_config.md](design/vf_config.md), section 7). Git runs through `git_wrapper_ex` v0.7.0, vendored unmodified ([VENDOR.md](vendor/git_wrapper_ex/VENDOR.md)), and every git process is started through `Vf.Exec` (ADR-E17).
- **Policy files.** Values come from these sources, from lowest to highest precedence: the built-in defaults, the user file, the repository file, the `vf.*` keys in git config, `.env`, and the process environment. The repository file can lock a key against the three highest sources. The commit agent and its consent are read from the user and local sources only, so a repository file cannot turn them on. The files are JSON, because the standard library has no TOML parser.
- **The delivery queue.** Once a run is recorded, a flush pass sends the spooled events to the sinks that the user file declares, at least once. A detached `vf flush --background` starts when events are due. Delivery never changes a command's exit code, and a sink that keeps refusing is held back by a breaker. Two file sinks, `otlp` and `transporter`, are built; the HTTP and WakaTime sinks are not. There is no daemon: the CLI is a short-lived process, and only `vf` starts an OTP application ([ARCHITECTURE.md](design/ARCHITECTURE.md) section 4, ADR-E16).

The decisions behind these choices are recorded in [design/DECISIONS.md](design/DECISIONS.md).

## Installation

### Requirements

- Elixir 1.20.5 on OTP 29.1.3, the versions that CI pins. Every app declares `elixir: "~> 1.20"`.
- git 2.54 or later, and `just` 1.58 or later. `vf doctor` checks the git minimum, and the `just` minimum when the repository has a justfile or names a recipe. `vf test` and the `just` recipes need `just`.

### Build and install

Run `mix deps.get` from the root, then:

```sh
scripts/build_vf.sh          # builds the escript in apps/vf and prints the path of the binary
scripts/install_vf.sh [dir]  # builds, then copies vf to dir
```

`build_vf.sh` sends mix's output to stderr, so the binary path is the only thing on stdout. The binary is `apps/vf/vf`, which `.gitignore` excludes. `install_vf.sh` copies `vf` to the directory given. Without one, it uses the folder of the `vf` already on the PATH, or `~/.local/bin` when there is none, and it replaces an older `vf` there.

### Checks

- `just vf-check` runs `dprint check` (Markdown), `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix credo --strict`, `mix dialyzer` and `mix doctor`.
- `just vf-test` runs `MIX_ENV=test mix test` for the umbrella. `mix test` in one app's directory runs that app's tests.
- CI (`.github/workflows/ci.yml`) runs these gates on every pull request into `dev` and on every push to `dev`. It also runs `mix coveralls` in each app, which must reach 100%, and it installs zsh and fish for the completion tests.

## Setup

### Initialise a repository

Run `vf init` in the repository. It writes the branch model to the `gitflow.*` git config keys, creates `master` and `dev` where they are missing, and excludes `.wt/`. `vf init --namespace <name>` also writes `vf.namespace`. `vf clone URL DIR` clones a repository and then runs `init` in it.

### Policy files

`vf` reads these files. A file can carry the vibeflow name, which vf writes, or the vf name. If more than one of the repository names exists, vf stops with a precondition error, and it does the same for more than one of the user names.

| File                                         | Where                                                        | Layer      |
| -------------------------------------------- | ------------------------------------------------------------ | ---------- |
| `.vibeflow.json` or `.vf.json`               | repository root                                              | repository |
| `.config/vibeflow.json` or `.config/vf.json` | repository                                                   | repository |
| `vibeflow.json` or `vf.json`                 | `$XDG_CONFIG_HOME`, or `~/.config` when it is unset or empty | user       |

The layers and their precedence are listed in [How it works](#how-it-works).

The `.example` folder is planned and not built yet, and the repository does not have one. `vf config.sample [--force]` is planned and not built yet, so `vf` answers it with "unknown command" and exit 2.
