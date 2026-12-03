# Docs

This folder is the index of the project's documents. It holds no design text of its own. The documents are where the sections below say they are, and this page links to them.

## Where documents go

- **Design documents** go in `design/`, flat, one level deep. The file for an app is `design/<app>.md`, for example `design/vf_config.md`. Cross-cutting documents such as `ARCHITECTURE.md` and `DECISIONS.md` sit at the same level.
- **Changelog**: `CHANGELOG.md` at the repository root. See [the changelog format](#changelogmd) below.
- **Overview**: `README.md` at the repository root.

## Design documents

| File | Covers |
|---|---|
| [ARCHITECTURE.md](../design/ARCHITECTURE.md) | An excerpt of the architecture: the shape and app mapping (§1, §2), behaviours (§3), supervision and the exit path (§4, §5), the data flow (§6) and testing (§9). It ends with the change notes of 2026-12-02 and 2026-12-03. |
| [DECISIONS.md](../design/DECISIONS.md) | An excerpt of the ADR-E records that bear on `vf_config` and `vf_interface` (E01, E02, E04, E05, E09, E11, E12, E13, E16, E17). |
| [vf_cli.md](../design/vf_cli.md) | The `vf doctor` command: its checks, output, exit codes, invariants and tests. |
| [vf_config.md](../design/vf_config.md) | `vf_config`: the policy layers and precedence, the load algorithm, the key table, the default policy document, the branch-flow keys and the decisions. |
| [vf_interface.md](../design/vf_interface.md) | `vf_interface`: the callbacks, structs and rules of the git backend, the forge, the release target, the commit-message agent, the delivery sink, the pipeline action and the transporter. |
| [vf_repo.md](../design/vf_repo.md) | `vf_repo`: the forge access, the diverting function, the api and wrapper transports, the registry and the stubs. |

`design/specs/` holds the migrated spec files, in the subfolders `vf_config/` and `vf_interface/`. It is not flat, so it is not in the table above. See [design/specs/](../design/specs/).

Some status lines in these documents predate the code. `vf_config.md` and `vf_interface.md` say nothing is built yet, and `vf_cli.md` says the command-line entry is not built. The code and `CHANGELOG.md` show what is built now.

## CHANGELOG.md

`CHANGELOG.md` sits at the repository root. Each entry is written in the pull request that makes the change, before merge. An entry is one bullet under `## Unreleased`:

```
- <bump>: <summary>
```

- `<bump>` is `major`, `minor` or `patch`. A change with no bump takes the default of its topic: `feature` is `minor`, and `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore` and `nfr` are `patch`.
- A release takes the highest bump among its changes and applies it once to the latest `vX.Y.Z` tag on `master`. The bumps do not add up.
- `vf_changelog` writes entries in the form `- <bump>: <summary> (<topic>, PR #<n>)`, at the end of the `## Unreleased` section. No command calls it yet, so entries are written by hand, without the topic and PR suffix.
