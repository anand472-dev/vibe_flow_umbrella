# Docs

This folder is the index of the project's documents. It holds no design text of its own. The documents are where the sections below say they are, and this page links to them.

## Where documents go

- **Design documents** go in `design/`, flat, one level deep. The file for an app is `design/<app>.md`, for example `design/vf_config.md`. Cross-cutting documents such as `ARCHITECTURE.md` and `DECISIONS.md` sit at the same level. Every app document follows [the design template](design-template.md).
- **Changelog**: `CHANGELOG.md` at the repository root. See [the changelog format](#changelogmd) below.
- **Overview**: `README.md` at the repository root.

## Design documents

| File                                         | Covers                                                                                                                                                                                                                                                                                                                             |
| -------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [ARCHITECTURE.md](../design/ARCHITECTURE.md) | The shape of the umbrella: the apps and their dependencies (§1, §2), the behaviours (§3), the supervision tree and the exit path (§4, §5), the data flow of a state-changing command (§6), the storage layout (§7) and the testing architecture (§9). It has no §8, and it ends with the change notes of 2026-12-02 to 2026-12-04. |
| [DECISIONS.md](../design/DECISIONS.md)       | The ADR-E records E01, E02, E09, E11, E12, E16, E17 and E18, with the amendments and notes that follow them.                                                                                                                                                                                                                       |
| [vf_cli.md](../design/vf_cli.md)             | `vf doctor`: its checks, output, exit codes, invariants and tests.                                                                                                                                                                                                                                                                 |
| [vf_commit.md](../design/vf_commit.md)       | The commit-message agent behaviour, its adapters and its prompt. The adapters are stubs in this build.                                                                                                                                                                                                                             |
| [vf_config.md](../design/vf_config.md)       | The policy: the layers and precedence, the load, the key table, the default policy document, the branch-flow keys and the decisions.                                                                                                                                                                                               |
| [vf_delivery.md](../design/vf_delivery.md)   | The delivery queue: the sinks, the flush pass, the breaker, the background kick and `vf flush`.                                                                                                                                                                                                                                    |
| [vf_git.md](../design/vf_git.md)             | The git behaviour, `Vf.Git.Backend`, and the wrapper that implements it.                                                                                                                                                                                                                                                           |
| [vf_interface.md](../design/vf_interface.md) | The callbacks, structs and rules of the behaviours that the apps implement: git backend, forge, commit agent, delivery sink, pipeline action and transporter.                                                                                                                                                                      |
| [vf_pipeline.md](../design/vf_pipeline.md)   | The command pipeline: the run order, the `Action` contract, the record step and the trace.                                                                                                                                                                                                                                         |
| [vf_repo.md](../design/vf_repo.md)           | The forge access: the diverting function, the api and wrapper transports, the registry and the stubs.                                                                                                                                                                                                                              |
| [vf_waka.md](../design/vf_waka.md)           | The transporter contract and its live adapter, which is a stub in this build.                                                                                                                                                                                                                                                      |

Status lines in these documents can lag the code. The code and `CHANGELOG.md` show what is built now.

## CHANGELOG.md

`CHANGELOG.md` sits at the repository root. Each entry is written in the pull request that makes the change, before merge. An entry is one bullet under `## Unreleased`:

```
- <bump>: <summary>
```

- `<bump>` is `major`, `minor` or `patch`. A change with no bump takes the default of its topic: `feature` is `minor`, and `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore` and `nfr` are `patch`.
- A release takes the highest bump among its changes and applies it once to the latest `vX.Y.Z` tag on `master`. The bumps do not add up.
- `vf_changelog` writes entries in the form `- <bump>: <summary> (<topic>, PR #<n>)`, at the end of the `## Unreleased` section. No command calls it yet, so entries are written by hand, without the topic and PR suffix.
