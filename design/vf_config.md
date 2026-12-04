# vf_config: design

Status: design, confirmed by the owner on 2026-12-02. Built in `apps/vf_config`, checked on 2026-12-04: the key table, the layers and the load, the user and repository files, `.env`, the runtime variables, the namespace, the sinks loader, the branch-flow keys, the size-exclude rule, the fingerprint, and the git-backend and forge-transport resolution. Its tests are in `apps/vf_config/test`. Not built: the `vf policy` set, add and unset forms (`vf` refuses them). This document stands on its own: every key, rule, test and decision it depends on is stated here.

## 1. Purpose and scope

vf_config resolves the policy for a repository. A policy is the set of configuration values that govern commands, release steps, commit messages, delivery sinks and forge access. The app reads values from built-in defaults, a user file, a repository file, local git configuration, a `.env` file and the process environment. It applies a fixed precedence, validates every value, and produces a fingerprint of the result.

vf_config owns:

- the key table: names, value types, defaults and validation (§11);
- layer precedence, the rule for locked keys, and the rule for agent keys (§6, §7);
- the base-tip rule: a topic branch reads the repository policy file from the tip of its base branch (§7);
- the runtime variables and the `env:` references (§9);
- the sinks loader, which reads sink declarations from the user file. The sink behaviour is in vf_interface (§8, D15) and is built in vf_delivery;
- the list of known commit-message agents (§11.1);
- the branch-flow keys: the long-running branches, the topic types, their parents, formats and version bumps (§11.3). The branch app owns what they do;
- the policy fingerprint (§13).

Out of scope: gate rules, the `vf policy` command, and coverage applied to a report.

## 2. Terms

- **Policy**: the resolved map from each key to its value, with the layer that supplied each value.
- **Layer**: one source of values, with a fixed rank (§6).
- **Namespace**: a short lowercase name that scopes the user file object and the runtime variables. It is declared only in the repository (§8).
- **Locked key**: a key that the repository policy file lists under `locked`. Values from higher layers are ignored for it.
- **Base-tip read**: reading the repository policy file from the tip of a base branch, not from the working tree.
- **Runtime name**: an environment variable name that encodes a key, such as `VF__COMMIT__MAX_LINES`.

## 3. Position in the system

Dependencies of vf_config:

- `vf_config` → `vf_interface`: the git behaviour (`Vf.Git.Backend`, §18).
- `vf_config` → `vf_git`: builds the git backend for `namespace/1` and `load/3`.
- Test only: `vf_testrepo`, which provides `Vf.TestRepo`, a template repository copied for each test, and `Vf.TestRepo.Tmp`, temporary paths (checked 2026-12-04).
- No other umbrella dependency. vf_config does not depend on vf_schema, because its API uses no vf_schema type.

Consumers and how they receive policy:

- `vf_pipeline` resolves policy once, at preflight, and passes the resolved policy down in its run context. Edge: `vf_pipeline` → `vf_config`.
- `vf_cli` resolves policy for the policy command and the doctor command. Edge: `vf_cli` → `vf_config`.
- `vf_flow` reads the branch-flow keys (§11.3) for the flow commands. Edge: `vf_flow` → `vf_config` (checked 2026-12-04; `mix.exs` of vf_flow).
- Every other app that needs a value receives it as an argument. They do not depend on vf_config. This includes the spool, delivery, quality and commit apps.
- `vf_repo` does not depend on vf_config. Its branch-name check takes the name pattern as an argument.
- `vf_reconcile`, `vf_branch`, `vf_composite` and `vf_release` receive their policy values as arguments, the same way. They do not depend on vf_config.

The dependency graph must stay acyclic. The Elixir cross-reference tool checks this (`mix xref graph --format cycles`).

## 4. Public API

```elixir
defmodule Vf.Config do
  @type source :: :default | :user | :repo | :local | :dotenv | :runtime
  @type value ::
          {:bool, boolean()} | {:int, non_neg_integer()} | {:percent, float()} |
          {:str, String.t()} | {:list, [String.t()]}
  @type config_error ::
          {:precondition, String.t()} | {:invalid, key :: String.t(), reason :: String.t()} |
          {:unreadable, Path.t()}
  # Every config_error exits with code 2.

  @spec load(repo_root :: Path.t() | nil, user_file :: Path.t(), env :: %{String.t() => String.t()}) ::
          {:ok, Vf.Config.Loaded.t()} | {:error, config_error()}
  @spec namespace(repo_root :: Path.t()) :: {:ok, String.t() | nil} | {:error, config_error()}
  @spec sinks(user_file :: Path.t()) :: {:ok, Vf.Config.SinkLoad.t()} | {:error, config_error()}
  @spec fingerprint(Vf.Config.Policy.t()) :: String.t()
  @spec keys_in(Vf.Config.Policy.t()) :: [String.t()]
  @spec source_of(Vf.Config.Policy.t(), key :: String.t()) :: source()
  @spec git_backend(Vf.Config.Policy.t(), command :: String.t()) :: :wrapper | :cli
  @spec forge_transport(Vf.Config.Policy.t(), command :: String.t()) :: :cli | :api | :wrapper
end
```

- `load/3` takes the repository root (`nil` outside a repository), the user file path, and the process environment. It reads `<repo_root>/.env` itself.
- `namespace/1` takes the repository root. It reads `vf.namespace` from `.git/config`, falling back to the repository policy file (§7).
- `sinks/1` takes only the user file path. It reads no runtime variables, so it has no environment argument.
- `keys_in/1` returns the dotted policy keys present in a policy.

Structs:

- `Vf.Config.Policy`: `values` (`%{key => value}`) and `sources` (`%{key => source}`).
- `Vf.Config.Loaded`: `policy` and `warnings` (a list of strings).
- `Vf.Config.SinkLoad`: `sinks` (a list of `%{key: "ns.name", kind: String.t(), raw: map}`) and `warnings`.
- A sink key is the string `"<namespace>.<name>"` (D19). The kind-specific fields are owned by vf_delivery.

## 5. Modules

Every module is pure except where marked.

| Module                                                       | Role                                                                                                                                                                             |
| ------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `Vf.Config`                                                  | Facade. Delegates to the modules below, with no logic of its own.                                                                                                                |
| `Vf.Config.Key`                                              | The key table: name, value type, default and validator. The only source of defaults.                                                                                             |
| `Vf.Config.Layer`                                            | Merges ordered layers into a `Policy`. Applies `locked` and the repository-layer rule for agent keys. Returns warnings.                                                          |
| `Vf.Config.Files`                                            | I/O. Reads the repository policy file (checks that only one candidate exists) and the user file (namespace objects only). Maps decode errors to `{:unreadable}` or `{:invalid}`. |
| `Vf.Config.Dotenv`                                           | Parses `.env` text into a map (decided, A8).                                                                                                                                     |
| `Vf.Config.Runtime`                                          | Maps the process environment and a namespace to the `:runtime` layer. Skips control variables.                                                                                   |
| `Vf.Config.GitSource`                                        | I/O through the git behaviour. Reads `vf.namespace` and the local `vf.*` keys, and applies the base-tip rule.                                                                    |
| `Vf.Config.Fingerprint`                                      | Canonical serialisation, then SHA-256.                                                                                                                                           |
| `Vf.Config.Policy`, `Vf.Config.Loaded`, `Vf.Config.SinkLoad` | Structs.                                                                                                                                                                         |

Config has no process. It is a function that reads files and git. Nothing in this app runs under a supervisor.

## 6. Layers and precedence

Lowest rank first. A later layer overrides an earlier one.

| Rank | Source     | Read from                                                      | Notes                                                            |
| ---- | ---------- | -------------------------------------------------------------- | ---------------------------------------------------------------- |
| 1    | `:default` | The key table                                                  | Every key has a default.                                         |
| 2    | `:user`    | `~/.config/vibeflow.json`, the object for the active namespace | Read only when a namespace is set. Never supplies the namespace. |
| 3    | `:repo`    | `.vibeflow.json` or `.config/vibeflow.json`, only one of them  | Committed to the repository. May declare `locked`.               |
| 4    | `:local`   | `vf.*` keys in `.git/config`                                   | Never shipped with a clone.                                      |
| 5    | `:dotenv`  | `<repo_root>/.env`                                             | Its own source, not merged into the process environment (D1).    |
| 6    | `:runtime` | Process environment, names `<NS>__…`                           | Read only when a namespace is set.                               |

## 7. Load algorithm

`load/3` runs these steps in order.

1. Start from the defaults, with every key's source set to `:default`.
2. If the repository root is `nil`, stop after step 1 with no namespace. The user file and the runtime layer are not read, and no repository layer exists.
3. Resolve the namespace. `vf.namespace` in `.git/config` is checked first, then the `namespace` key of the repository policy file. If both are set and they differ, the result is `{:precondition, _}` (A2).
4. Find the repository policy file. If both `.vibeflow.json` and `.config/vibeflow.json` exist, the result is `{:precondition, _}`. In a linked worktree, or during a stopped rebase, when `gitflow.branch.<b>.base` is set for the current branch, read the file from the tip of `refs/heads/<base>`. If that base ref does not exist, the result is `{:precondition, _}`. Otherwise read the file from the working tree. A stopped rebase of a detached HEAD has no branch, so it reads the working tree. The only base key read is the per-branch `gitflow.branch.<b>.base`. The key `gitflow.branch.<type>.parent` routes branch types and is never read here.
5. If the user file exists, read the object for the namespace (A3).
6. Read the `vf.*` keys from `.git/config`.
7. If `<repo_root>/.env` exists, parse it (A3).
8. Read the runtime variables for the namespace.
9. Merge the layers in rank order. Any key in the repository file's `locked` list ignores values from the `:local`, `:dotenv` and `:runtime` layers, and adds a warning.
10. For `commit.message.agent` and `commit.message.assume_consent`, a value from the repository layer is ignored, adds a warning, and the key resolves to its default. Values from the other layers are honoured (A6).
11. Validate every resolved value against its key type. A bad value is `{:invalid, key, reason}`.
12. Return `{:ok, Loaded}` with the policy and warnings.

Config never writes to any file (I3).

## 8. Namespace rules

- The namespace is declared only in the repository: `vf.namespace` in `.git/config`, or the `namespace` key of the repository policy file. It is never read from the user file (I2).
- Without a namespace, the user file is not read for policy and the runtime layer is empty.
- The namespace must match `^[a-z][a-z0-9]*$` (A7). Because it contains no underscore, the separator `__` is unambiguous (I10).

## 9. Runtime variables and `env:` references

A runtime name is `<NS>__<SEG>__<SEG>…`, in uppercase.

- `<NS>` is the namespace, uppercased.
- Each dot in a key becomes `__`. Underscores inside a segment stay single.

Examples: `commit.max_lines` is `VF__COMMIT__MAX_LINES`. `git.backend.status` is `VF__GIT__BACKEND__STATUS`. `commit.message.agent` is `VF__COMMIT__MESSAGE__AGENT`.

Rules:

- The first `__` separates the namespace from the rest. The rest maps back to the dotted key (I10).
- A name with only single underscores is not a policy variable. `ACME_COMMIT_MAX_LINES` is not read.
- Control variables are never policy, even when they have the same shape. The control variables are `VF_NO_FLUSH`, `VF__ACTOR_FLAG` and `VF__VERSION`.
- A name with the namespace prefix whose key is not in the key table is ignored (A4).

An `env:KEY` value in any policy file is read from `.env` only (I8). The process environment does not feed it. A process environment value reaches a key only through the `:runtime` layer.

## 10. Policy files and key schema

Keys are written as nested JSON objects that map onto their dotted names. For example, `commit.max_lines` is written `{"commit": {"max_lines": 500}}`. Key names are snake_case. A JSON `null` means unset. It is valid only for keys whose default is unset (§11.2, D20).

- **Repository policy file** (`.vibeflow.json` or `.config/vibeflow.json`): one top-level object. It may contain a top-level `"namespace"` string, a top-level `"locked"` list of dotted keys, and the key objects (A1). Unknown keys are warnings (A4).
- **User file** (`~/.config/vibeflow.json`): `{"<ns>": {…key objects…, "sinks": [...]}}`. Only the object for the active namespace is read for policy. `sinks/1` reads the `sinks` array of every namespace object.
- **`.env`**: `KEY=VALUE` lines. A `#` at the start of a line begins a comment. A value may be wrapped in single or double quotes. There is no `export` keyword and no interpolation (A8).

## 11. Key table

A value outside the options listed for its key is `{:invalid, key, reason}`.

| Key                                                          | Type          | Default                                         | Notes                                                                                                                                                              |
| ------------------------------------------------------------ | ------------- | ----------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `branches.linear`                                            | bool          | `true`                                          |                                                                                                                                                                    |
| `branches.name_pattern`                                      | regex         | `^[a-z0-9]+(-[a-z0-9]+)*$`                      | Applies to every branch name, together with the type's format (D30)                                                                                                |
| `branches.version_pattern`                                   | regex         | `^v?[0-9]+\.[0-9]+\.[0-9]+$`                    |                                                                                                                                                                    |
| `flow.<class>.<branch>.<field>`, `flow.topic.<type>.<field>` | see §11.3     | see §11.3                                       | The branch-flow keys (§11.3)                                                                                                                                       |
| `commit.max_lines`                                           | int           | `3000`                                          | 0 means no limit                                                                                                                                                   |
| `commit.max_file_lines`                                      | int           | `1000`                                          | per counted file                                                                                                                                                   |
| `commit.max_files`                                           | int           | `10`                                            | 0 means no limit                                                                                                                                                   |
| `commit.size_exclude`                                        | list of regex | `["\\.md$", "\\.txt$", "\\.json$", "\\.toml$"]` | Last match wins. A pattern starting with `!` re-includes a file.                                                                                                   |
| `compliance.mode`                                            | str           | `audit`                                         | `strict` or `audit`                                                                                                                                                |
| `coverage.lines`                                             | percent       | `99`                                            | Fractional values allowed. Each project sets its own; typical value is 99.                                                                                         |
| `coverage.functions`                                         | percent       | `0`                                             | Fractional values allowed. Each project sets its own; typical value is 99.                                                                                         |
| `coverage.branches`                                          | percent       | `0`                                             | Fractional values allowed. Each project sets its own; typical value is 98.                                                                                         |
| `just.check_recipe`                                          | str           | `vf-check`                                      |                                                                                                                                                                    |
| `just.test_recipe`                                           | str           | `vf-test`                                       |                                                                                                                                                                    |
| `just.commit_recipe`                                         | str           | unset                                           |                                                                                                                                                                    |
| `just.release_recipe`                                        | str           | `vf-release`                                    | Empty means the step never runs                                                                                                                                    |
| `just.build_recipe`                                          | str           | `vf-build`                                      | Empty means the step never runs                                                                                                                                    |
| `just.publish_recipe`                                        | str           | `publish`                                       | Empty means the step never runs. A failure of the recipe fails loudly: `just` exits non-zero and the publish step fails with `publish-failed`.                     |
| `test.env_fingerprint`                                       | list of str   | `[]`                                            | Environment variable names included in the test fingerprint                                                                                                        |
| `release.type`                                               | str           | unset                                           | `npm`, `hex` or `forge`. Unset means no publish step runs (D22).                                                                                                   |
| `git.backend`                                                | str           | `wrapper`                                       | `wrapper` or `cli` (§12)                                                                                                                                           |
| `git.backend.<command>`                                      | str           | unset                                           | Per-command override (§12)                                                                                                                                         |
| `commit.message.agent`                                       | str           | unset                                           | One of the names in §11.1. Honoured from the user, local, `.env` and runtime layers, not the repository layer (A6). Unset means a person writes every message.     |
| `commit.message.assume_consent`                              | bool          | `false`                                         | Skips the per-run question before a diff is sent to an agent. Same layers as `commit.message.agent`.                                                               |
| `commit.message.style`                                       | str           | `plain`                                         | `conventional` or `plain`                                                                                                                                          |
| `commit.message.subject_max`                                 | int           | `72`                                            |                                                                                                                                                                    |
| `commit.message.allow_coauthor`                              | bool          | `false`                                         | Allows a `Co-Authored-By:` line in an agent message                                                                                                                |
| `commit.message.timeout_secs`                                | int           | `60`                                            | Per agent call. 0 is refused.                                                                                                                                      |
| `privacy.identity`                                           | str           | `hashed`                                        | Identity stays hashed                                                                                                                                              |
| `privacy.send_branch_names`                                  | bool          | `true`                                          |                                                                                                                                                                    |
| `privacy.send_file_paths`                                    | str           | `relative`                                      | Read by the pipeline only                                                                                                                                          |
| `forge.flavour`                                              | str           | unset                                           | `forgejo`, `github`, `gitlab` or `gitea`. `codeberg` is not accepted; the host `codeberg.org` is detected as forgejo. Names the forge before its host is detected. |
| `forge.transport`                                            | str           | `cli`                                           | `cli`, `api` or `wrapper` (§12.1)                                                                                                                                  |
| `forge.transport.<command>`                                  | str           | unset                                           | Per-command override (§12.1)                                                                                                                                       |
| `forge.token_env`                                            | str           | `VF_FORGE_TOKEN`                                | An environment variable name matching `[A-Za-z_][A-Za-z0-9_]*`. Any other value is invalid.                                                                        |

Config owns the keys and their validation only. The meaning of the forge and privacy values is owned by the forge and pipeline apps.

### 11.1 Known agents

The list of known commit-message agents is owned by this app: `agy`, `copilot`, `codex`, `cursor`, `claude`. A value of `commit.message.agent` that is not in this list is `{:invalid}`. The spelling `codes` is not accepted; the value is `codex` (D25).

### 11.2 Default policy document

This is the built-in default configuration, written in the policy file shape of §10. Every key in §11 is present. A `null` marks a key that is unset by default. The per-command keys `git.backend.<command>` and `forge.transport.<command>` have no default, so they are absent.

```json
{
  "branches": {
    "linear": true,
    "name_pattern": "^[a-z0-9]+(-[a-z0-9]+)*$",
    "version_pattern": "^v?[0-9]+\\.[0-9]+\\.[0-9]+$"
  },
  "commit": {
    "max_lines": 3000,
    "max_file_lines": 1000,
    "max_files": 10,
    "size_exclude": ["\\.md$", "\\.txt$", "\\.json$", "\\.toml$"],
    "message": {
      "agent": null,
      "assume_consent": false,
      "style": "plain",
      "subject_max": 72,
      "allow_coauthor": false,
      "timeout_secs": 60
    }
  },
  "compliance": {
    "mode": "audit"
  },
  "coverage": {
    "lines": 99,
    "functions": 0,
    "branches": 0
  },
  "just": {
    "check_recipe": "vf-check",
    "test_recipe": "vf-test",
    "commit_recipe": null,
    "release_recipe": "vf-release",
    "build_recipe": "vf-build",
    "publish_recipe": "publish"
  },
  "test": {
    "env_fingerprint": []
  },
  "release": {
    "type": null
  },
  "flow": {
    "root": {
      "master": {"upstream_strategy": "ff", "downstream_strategy": "rebase", "tag": true, "worktree": false}
    },
    "base": {
      "dev": {"branched_from": "master", "integrate_into": "master", "upstream_strategy": "ff", "downstream_strategy": "rebase", "tag": true, "worktree": false}
    },
    "support": {
      "support": {"branched_from": "master", "integrate_into": "master", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "support", "format": "^v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$", "tag": true, "worktree": false}
    },
    "release": {
      "release": {"branched_from": "dev", "integrate_into": "master", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "release", "format": "^v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$", "tag": true, "worktree": false}
    },
    "topic": {
      "feature": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "feature", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "minor", "worktree": true},
      "bugfix": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "bugfix", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "doc": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "doc", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "chore": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "chore", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "test": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "test", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "ci": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "ci", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "nfr": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "nfr", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true},
      "refactor": {"branched_from": "dev", "integrate_into": "dev", "upstream_strategy": "ff", "downstream_strategy": "rebase", "prefix": "refactor", "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$", "tag": false, "default_version_bump": "patch", "worktree": true}
    }
  },
  "git": {
    "backend": "wrapper"
  },
  "privacy": {
    "identity": "hashed",
    "send_branch_names": true,
    "send_file_paths": "relative"
  },
  "forge": {
    "flavour": null,
    "transport": "cli",
    "token_env": "VF_FORGE_TOKEN"
  }
}
```

The file-level keys, which are not policy keys, have these defaults:

- Repository policy file: `"namespace": null` (no namespace declared) and `"locked": []` (nothing locked). Both sit at the top level, beside the key objects.
- User file: each namespace object carries `"sinks": []` (no sinks). The shape is `{"<namespace>": {"sinks": []}}`.

The document has these properties, and the tests in §16 check them:

- It loads with no warnings and resolves to exactly the values of §11 (P-38).
- A `null` is accepted only for keys whose default is unset: `commit.message.agent`, `just.commit_recipe`, `forge.flavour`, `release.type` and `namespace`. Anywhere else, a `null` is `{:invalid, key, reason}` (P-39).

### 11.3 Branch-flow keys

The flow keys describe the branch model. Config owns their names, values and validation (D29). The branch app owns what the keys do.

Key pattern: `flow.root.<branch>.<field>` (master only), `flow.base.<branch>.<field>`, `flow.support.<branch>.<field>`, `flow.release.<branch>.<field>` and `flow.topic.<type>.<field>`. The master branch has only `upstream_strategy`, `downstream_strategy`, `tag` and `worktree`. The other branches have every field below.

| Field                  | Type        | Values                                                                                              |
| ---------------------- | ----------- | --------------------------------------------------------------------------------------------------- |
| `branched_from`        | branch name | `master`, `dev`, `release/<version>` or `support/<version>`: the flow's long-running branches (D31) |
| `integrate_into`       | branch name | as `branched_from` (D31)                                                                            |
| `upstream_strategy`    | str         | `ff` or `rebase`                                                                                    |
| `downstream_strategy`  | str         | `ff` or `rebase`. Merge commits are never produced, because neither strategy makes one.             |
| `prefix`               | str         | the prefix of the branch name, such as `feature`                                                    |
| `format`               | regex       | a regular expression, checked as a regex at load (G5)                                               |
| `tag`                  | bool        | `true` or `false` (D33)                                                                             |
| `default_version_bump` | str         | `major`, `minor` or `patch`                                                                         |
| `worktree`             | bool        | `true` or `false`                                                                                   |

Defaults:

| Branch                                                    | Class   | branched_from | integrate_into | Strategies  | prefix        | format                                      | tag   | default_version_bump | worktree |
| --------------------------------------------------------- | ------- | ------------- | -------------- | ----------- | ------------- | ------------------------------------------- | ----- | -------------------- | -------- |
| `master`                                                  | root    | none          | none           | ff / rebase | none          | none                                        | true  | none                 | false    |
| `dev`                                                     | base    | master        | master         | ff / rebase | none          | none                                        | true  | none                 | false    |
| `support`                                                 | support | master        | master         | ff / rebase | `support`     | `^v(0\|[1-9][0-9]*)([.](0\|[1-9][0-9]*))?$` | true  | none                 | false    |
| `release`                                                 | release | dev           | master         | ff / rebase | `release`     | the same format as `support`                | true  | none                 | false    |
| `feature`                                                 | topic   | dev           | dev            | ff / rebase | `feature`     | `^[a-z][a-z0-9]*([-_][a-z0-9]+)*$`          | false | minor                | true     |
| `bugfix`, `doc`, `chore`, `test`, `ci`, `nfr`, `refactor` | topic   | dev           | dev            | ff / rebase | the type name | the same topic format                       | false | patch                | true     |

Rules:

- A new topic type takes the topic defaults (D32). Its prefix is its own name.
- A new base branch takes the base defaults (D32).
- A branch name is valid only if it passes `branches.name_pattern` and its type's `format` (D30). The pipeline's preflight applies both checks before any branch is created; config supplies the values. The other git-flow rules are checked the same way (D34).
- `branched_from` and `integrate_into` take only the flow's long-running branches (D31). Any other name is `{:invalid}`.
- `upstream_strategy` and `downstream_strategy` take `ff` or `rebase` only (D29).

## 12. Git backend selection

- `git.backend` accepts `wrapper` (the default) or `cli`. Any other value, including `git2`, is `{:invalid}` at load.
- `git.backend.<command>` overrides `git.backend` for one command. Resolution order: the command key, then the global key, then `wrapper`. In a policy file it is written as a literal dotted key at the top level, such as `"git.backend.status": "cli"`, because `git.backend` holds a value and cannot also be an object (D21).
- `cli` is accepted by config. In this build, the `cli` implementation refuses every call, so a command that selects it exits 2 with a message naming the backend. Nothing falls back to another backend.
- `vf git` always uses the `wrapper` backend, whatever the keys say (D9). It runs git and records the call. Its `push` subcommand is refused with exit 2, and nothing runs (D9).

Reason: the wrapper is the only working backend. The `cli` backend is a stub until it is built, and a silent fallback would hide the difference.

### 12.1 Forge transport selection

- `forge.transport` accepts `cli` (the default), `api` or `wrapper`. Any other value is invalid at load.
- `forge.transport.<command>` overrides `forge.transport` for one command. Resolution order: the command key, then `forge.transport`, then `cli`. In a policy file it is a literal dotted key at the top level, as `git.backend.<command>` is (D21).
- `wrapper` runs the git-level forge calls through the vendored git wrapper. Every other forge call exits 2 with not-available, unless an override names `cli` or `api` for that command. Nothing falls back silently (D23).

## 13. Fingerprint

`fingerprint/1` takes the resolved values only, not the sources (A10).

1. Build a list of `{key, value}` pairs for every key in the policy, sorted by key.
2. Serialise the list as canonical JSON: sorted keys, LF line endings, no whitespace. Floats use the shortest round-trip form.
3. Return `"sha256:"` followed by the first 16 lowercase hex digits of the SHA-256 digest.

Fingerprints use SHA-256, not BLAKE3, because SHA-256 is in the standard library and BLAKE3 is not (D12). Tests compare the fixture by structure and length, not by bytes (P-11). Identical inputs give identical output on every platform (I5).

## 14. Errors, exit codes and messages

- Every config error exits with code 2.
- A JSON error always names the file and the decoder's reason. It adds a line and column when the decoder gives them (risk R1).
- A value that fails validation names its key.
- Outside a repository, no message suggests `--user`.

## 15. Invariants

- I1: a local, `.env` or runtime value never changes a locked key.
- I2: the namespace is never read from the user file.
- I3: `load` never writes to any file.
- I4: outside a repository, no message suggests `--user`.
- I5: identical inputs produce an identical fingerprint on every platform (sorted keys, LF).
- I6: `git_backend` resolves `git.backend.<command>` before `git.backend`, and `git.backend` before the `wrapper` default.
- I7: a value from `.env` is never reported with the `:runtime` source.
- I8: `env:KEY` reads only `.env`.
- I9: the user file is never the source of the namespace.
- I10: the separator `__` is unambiguous, because the namespace contains no underscore.

## 16. Test plan

Tests are ExUnit unless marked. "Real git" means a temporary repository created by `vf_testrepo`. "Tempdir" means temporary files with no repository.

| ID   | Kind                   | Case                                                                                                        | Assertion                                                                                                                                    |
| ---- | ---------------------- | ----------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| P-1  | ExUnit                 | Defaults table                                                                                              | Every key equals its default in §11, including `commit.message.*`. The default document of §11.2 contains every key in §11 and no other key. |
| P-2  | ExUnit                 | Repository file and user file both set `commit.max_lines`                                                   | The repository value wins                                                                                                                    |
| P-3  | ExUnit                 | A locked key is set in `.git/config`                                                                        | The local value is ignored and a warning is present (I1)                                                                                     |
| P-4  | ExUnit                 | Both `.vibeflow.json` and `.config/vibeflow.json` exist                                                     | `{:precondition, _}`, exit 2                                                                                                                 |
| P-5  | ExUnit                 | User file has no object for the namespace                                                                   | The user file is not read; keys without a namespace are unaffected                                                                           |
| P-6  | ExUnit                 | `VF_NO_FLUSH=1` in the environment                                                                          | Not a policy key; no warning                                                                                                                 |
| P-7  | ExUnit, real git       | `ACME__COMMIT__MAX_LINES=500`, with `vf.namespace = acme`                                                   | Value 500                                                                                                                                    |
| P-8  | ExUnit, real git       | Topic branch whose base holds a locked key changed in the working tree                                      | The locked value from the base commit wins (I1)                                                                                              |
| P-9  | ExUnit, real git       | No `gitflow.branch.<b>.base`, not in a worktree                                                             | The working-tree policy is read                                                                                                              |
| P-10 | ExUnit, real git       | Base key set, base ref missing                                                                              | `{:precondition, _}`, exit 2                                                                                                                 |
| P-11 | Golden fixture         | Fingerprint of the default policy                                                                           | Matches the fixture kept in the app's test/fixtures folder, by structure and length, not bytes                                               |
| P-12 | Property (stream_data) | Any two equal policies                                                                                      | Equal fingerprints. Changing one key changes the fingerprint.                                                                                |
| P-13 | ExUnit, tempdir        | `sinks/1` over two namespaces                                                                               | Keys `acme.local` and `other.local`                                                                                                          |
| P-14 | ExUnit, tempdir        | A sink with an unsupported kind                                                                             | A warning, not a failure                                                                                                                     |
| P-15 | ExUnit                 | `commit.size_exclude` with a `!` pattern                                                                    | Last match wins                                                                                                                              |
| P-16 | ExUnit                 | Error message outside a repository                                                                          | Contains no `--user` text (I4)                                                                                                               |
| P-17 | ExUnit                 | `commit.message.agent = "gpt"` in the user layer                                                            | `{:invalid, key, reason}`, exit 2                                                                                                            |
| P-18 | ExUnit                 | `git.backend = wrapper`, `git.backend.status = cli`                                                         | `git_backend(_, "status")` is `:cli`; `git_backend(_, "log")` is `:wrapper`; unset is `:wrapper` (I6). `cli` is refused at use (§12).        |
| P-19 | ExUnit                 | `commit.message.agent = "claude"` in the repository layer                                                   | Resolves to unset; a warning is present; the source is not `:repo`                                                                           |
| P-20 | ExUnit                 | `commit.message.assume_consent = true` in the repository layer                                              | Resolves to `false`; a warning is present                                                                                                    |
| P-21 | ExUnit                 | `commit.message.agent = "claude"` in local `vf.*` keys                                                      | Used; source `:local`                                                                                                                        |
| P-22 | ExUnit                 | `forge.flavour`, `forge.transport`, `forge.token_env` from defaults, repository and runtime; invalid values | Defaults are unset, `cli`, `VF_FORGE_TOKEN`; sources `:repo` and `:runtime`; invalid values are `{:invalid, key, _}`                         |
| P-23 | ExUnit                 | `fingerprint/1` of a one-key policy                                                                         | `sha256:` followed by the first 16 hex digits of SHA-256 over the canonical serialisation                                                    |
| P-24 | ExUnit                 | `commit.message.timeout_secs = 0`                                                                           | `{:invalid, ...}`, exit 2                                                                                                                    |
| P-25 | ExUnit                 | `git.backend = git2`                                                                                        | `{:invalid, "git.backend", _}`, exit 2                                                                                                       |
| P-26 | ExUnit, tempdir        | `.env` sets `VF__COMMIT__MAX_LINES=500`; no runtime value                                                   | Value 500, source `:dotenv`. When the runtime value is also set, the runtime value wins.                                                     |
| P-27 | ExUnit, tempdir        | `env:VF__FORGE__TOKEN`, with the variable only in the process environment                                   | Unresolved. With the same key in `.env`, resolved from `.env`.                                                                               |
| P-28 | ExUnit                 | `namespace = "my_ns"`                                                                                       | `{:invalid, "vf.namespace", _}`, exit 2                                                                                                      |
| P-29 | ExUnit                 | `ACME_COMMIT_MAX_LINES=500`, namespace `acme`                                                               | Not read. `ACME__COMMIT__MAX_LINES=500` is read.                                                                                             |
| P-30 | ExUnit, tempdir        | `locked: ["commit.max_lines"]`, and `.env` sets it                                                          | `.env` value ignored; warning present (I1)                                                                                                   |
| P-31 | ExUnit                 | User file path with and without `XDG_CONFIG_HOME`                                                           | `~/.config/vibeflow.json` when unset; `$XDG_CONFIG_HOME/vibeflow.json` when set (tempdir in tests)                                           |
| P-32 | ExUnit, real git       | `namespace(repo_root)` with `vf.namespace` in `.git/config` and a different value in the user file          | The `.git/config` value; the user file is ignored (I2)                                                                                       |
| P-33 | ExUnit, tempdir        | Namespace set in `.git/config` and differently in the repository file                                       | `{:precondition, _}`, exit 2 (A2)                                                                                                            |
| P-34 | ExUnit, tempdir        | A missing user file and a missing `.env`                                                                    | No error; neither layer contributes                                                                                                          |
| P-35 | ExUnit                 | Unknown key in the repository file                                                                          | A warning, not an error (A4)                                                                                                                 |
| P-36 | ExUnit, tempdir        | `sinks/1` with a temporary user file                                                                        | Sinks listed with keys `ns.name`                                                                                                             |
| P-37 | ExUnit                 | A malformed JSON file, and an invalid value                                                                 | The JSON error names the file and position; the invalid value's message names its key (§14)                                                  |
| P-38 | ExUnit, tempdir        | The default document of §11.2, as a user file and as a repository file                                      | Loads with no warnings; resolves to the values of §11; the document has every key of §11                                                     |
| P-39 | ExUnit                 | `null` for a key whose default is set, such as `coverage.lines`                                             | `{:invalid, key, reason}`, exit 2. `null` for `commit.message.agent` resolves to unset.                                                      |
| P-40 | ExUnit, tempdir        | `"git.backend.status": "cli"` as a literal top-level key                                                    | `git_backend(_, "status")` is `:cli`; other commands are unaffected (I6)                                                                     |
| P-41 | ExUnit                 | `release.type` set to `npm`, `hex`, `forge`, to a fourth value, and to `null`                               | The three values resolve. The fourth is `{:invalid, "release.type", _}`. `null` resolves to unset.                                           |
| P-42 | ExUnit                 | `forge.transport` set to `cli`, `api`, `wrapper`, and to a fourth value                                     | The three resolve. The fourth is `{:invalid, "forge.transport", _}`.                                                                         |
| P-43 | ExUnit                 | `forge.transport = "api"`, with the literal key `"forge.transport.status": "cli"`                           | `forge_transport(_, "status")` is `:cli`; every other command resolves to `:api`; with no override the default is `:cli` (§12.1)             |
| P-44 | ExUnit                 | `forge.flavour = "codeberg"`                                                                                | `{:invalid, "forge.flavour", _}`. A remote on `codeberg.org` still detects as forgejo.                                                       |
| P-45 | ExUnit                 | `commit.message.agent = "codes"`, and then `"codex"`                                                        | `codes` is `{:invalid, "commit.message.agent", _}`. `codex` is accepted.                                                                     |
| P-46 | ExUnit                 | the built-in flow defaults of §11.3                                                                         | every field of every built-in branch equals its default, and the default document of §11.2 contains all of them                              |
| P-47 | ExUnit                 | `flow.topic.feature.branched_from = "other"`                                                                | `{:invalid, "flow.topic.feature.branched_from", _}`                                                                                          |
| P-48 | ExUnit                 | `flow.topic.feature.upstream_strategy = "merge"`                                                            | `{:invalid, "flow.topic.feature.upstream_strategy", _}`                                                                                      |
| P-49 | ExUnit                 | `flow.topic.feature.format` set to an invalid regular expression                                            | `{:invalid, "flow.topic.feature.format", _}` at load (G5)                                                                                    |
| P-50 | ExUnit                 | `flow.topic.hotfix` set with only `prefix = "hotfix"`                                                       | every other field takes the topic default; `default_version_bump` is `patch`; `worktree` is `true` (D32)                                     |
| P-51 | ExUnit                 | `flow.base.ops` set with no fields                                                                          | every field takes the base default (D32)                                                                                                     |

## 17. Non-functional requirements and acceptance

- Design budget: `load` takes under 10 ms with a repository policy of 100 keys. This is reviewed, not asserted by a test.
- Coverage: thresholds are set per project (D18). The policy defaults are 99, 0 and 0 for lines, functions and branches (§11). This app's own gate follows its project's settings, typically 99 for lines, 99 for functions and 98 for branches.
- Acceptance: tests P-1 to P-51 pass. The cross-reference check shows no cycle. The `vf policy` command reads and writes exactly these keys, once it is built. A repository's own policy file loads with no warnings.

## 18. Interface behaviours used

Interface behaviours are defined in a single app, `vf_interface`. It contains callbacks only, no processes and no runtime dependencies. Each owning app implements its behaviour.

vf_config uses the git behaviour. The built callbacks are:

| Callback        | Used by vf_config for                              |
| --------------- | -------------------------------------------------- |
| `root/1`        | Finding the repository root                        |
| `head/1`        | Detecting a linked worktree and a stopped rebase   |
| `ref_tip/2`     | Resolving the base branch tip                      |
| `config_list/2` | Reading `vf.*` and `gitflow.branch.*.base` keys    |
| `show_file/3`   | Reading the repository policy file from a base tip |

The other behaviours in `vf_interface` are used by other apps: the forge behaviour (11 callbacks, one optional), the commit agent (6), the delivery sink (3), the pipeline action (5), and the transporter (2). vf_config does not use them.

## 19. Gaps

The gaps below are the work this design must close. The status column shows design coverage only. The code for these gaps is in `apps/vf_config` (see the status line above).

| #  | Gap                            | What it covers                                                                                        | Design coverage                                | Status                                                                                              |
| -- | ------------------------------ | ----------------------------------------------------------------------------------------------------- | ---------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| G1 | Layered policy                 | Defaults, user, repository, local and runtime layers                                                  | §5, §6                                         | Designed                                                                                            |
| G2 | Base-tip policy                | The repository policy read from the base branch tip in a worktree or a stopped rebase                 | §7 step 4; P-8 to P-10                         | Designed                                                                                            |
| G3 | Namespace setting              | The namespace declared only in the repository, never in the user file (I2)                            | §4 `namespace/1`; §8                           | Designed. The conflict rule is decided (A2).                                                        |
| G4 | Policy messages and exit codes | Policy error messages and exit codes; no `--user` text outside a repository (I4)                      | §14; P-16                                      | Designed. The JSON error position is a risk (R1).                                                   |
| G5 | Branch name patterns and flow  | The branch name rules, the version pattern, and the branch-flow keys that `vf start` and the flow use | §11, §11.3; regex syntax checked at load (D27) | Designed. Pipeline preflight applies the name checks and the flow rules (D34).                      |
| G6 | Sinks loader                   | The per-namespace `sinks` loader                                                                      | §4 `sinks/1`; P-13, P-14, P-36                 | Designed. The loader checks each sink's key and kind (D26); the delivery design validates the rest. |
| G7 | Coverage defaults              | Coverage defaults: lines 99, functions 0, branches 0                                                  | §11, D18                                       | Designed                                                                                            |

## 20. Decisions

Each decision was taken by the owner on the date given, unless marked as a design choice.

- **D1. `.env` is its own source (2026-12-02).** It ranks between local and runtime. `source_of` reports `:dotenv` for values from `.env`.
- **D2. Runtime names use double underscores (2026-12-02).** The form is `<NS>__<SECTION>__<KEY>`, as in `VF__FORGE__FLAVOUR`.
- **D3. `env:KEY` reads `.env` only (2026-12-02).**
- **D4. Key schema (2026-12-02).** The dotted keys of §11, written as nested JSON objects.
- **D5. User file location (2026-12-02).** `~/.config/vibeflow.json` on all three operating systems, with `XDG_CONFIG_HOME` honoured when it is set.
- **D6. Entry points (2026-12-02).** `load(repo_root, user_file, env)`, `namespace(repo_root)`, and `sinks(user_file)`.
- **D7. The pipeline resolves policy once (2026-12-02).** It passes the result down. Other apps do not depend on vf_config, except vf_flow, which reads the flow keys (§3).
- **D8. `vf_repo` does not depend on vf_config (2026-12-02).** The branch-name check takes the pattern as an argument.
- **D9. `vf git` runs git through the wrapper, and refuses `push` (2026-12-03).** It always uses the `wrapper` backend, and each call is recorded. A `push` subcommand is refused with "vf git: not available yet", exit 2, before the spool opens, so nothing runs. This changes the decision of 2026-12-02, which made `vf git` exit 2 on the `cli` backend.
- **D10. No dependency on vf_schema (2026-12-02).** The API uses no vf_schema type.
- **D11. Policy files are JSON (2026-11-30).** The standard library has no TOML parser, and runtime packages beyond the standard library are not allowed. TOML policy files are not read by this build.
- **D12. SHA-256 for fingerprints (2026-11-30).** The standard library has SHA-256, and BLAKE3 is not in the standard library. The digest is cut to 16 hex digits (design choice, §13).
- **D13. Git backends (2026-11-30).** `wrapper` is the default, `cli` is a stub, and other values are invalid. No NIF-based backend is allowed, because a NIF is a runtime dependency.
- **D14. Known agents are owned here (2026-11-30).** See §11.1.
- **D15. Behaviours in a single app (2026-12-02).** All interface behaviours are in `vf_interface`, not in their owning apps. This departs from the usual rule that a behaviour lives in the app that owns it.
- **D16. Zero runtime dependencies (2026-11-30).** Only the standard library and `:crypto`. No processes in this app.
- **D17. Agent keys from the repository layer are ignored (design choice).** A cloned repository must not be able to enable sending a diff to an agent, which is an outward-facing action. This is the reason for the repository-layer rule.
- **D18. Coverage thresholds are per project (2026-12-02).** The policy defaults for `coverage.lines`, `coverage.functions` and `coverage.branches` are 99, 0 and 0. A project sets its own values, typically 99, 99 and 98. It supersedes the 100% target of ADR-E09 for lines and functions.
- **D19. The sink key is a string (2026-12-02).** It has the form `"<namespace>.<name>"`, for example `acme.local`. The delivery behaviour's key callback returns this string. No separate sink key type exists.
- **D20. JSON `null` means unset (2026-12-02, design choice).** It is valid only for keys whose default is unset. The default document must show every key, including keys with no value, so `null` is the only way to write "unset" in JSON.
- **D21. Per-command overrides are literal dotted keys (2026-12-02, design choice).** `git.backend` holds a value, so it cannot also be an object. Its per-command overrides are therefore written as literal dotted keys, such as `"git.backend.status": "cli"`.
- **D22. `release.type` is a policy key (2026-12-02).** Values `npm`, `hex` and `forge`, default unset. Unset means no publish step runs. A forge target is performed by the publish recipe, which makes the files in `dist/`, followed by vf's creation of the release when none exists (with the notes `vf release <tag>`) and its upload of the files in `dist/`. Changed 2026-12-04: vf creates a missing release.
- **D23. `forge.transport` takes `wrapper` and per-command overrides (2026-12-02).** The resolution and the rule against silent fallback are in §12.1. `wrapper` covers git-level forge calls only.
- **D24. `codeberg` is not a `forge.flavour` value (2026-12-02).** The host `codeberg.org` is still detected as forgejo.
- **D25. The commit agent value is `codex` (2026-12-02).** The spelling `codes` is not accepted.
- **D26. The sink loader checks key and kind (2026-12-02).** The delivery design validates the kind-specific fields.
- **D27. Branch patterns are syntax-checked at load (2026-12-02).** The start command applies them.
- **D28. Agent keys are honoured from user, local, `.env` and runtime layers (2026-12-02).** The repository layer is ignored, with a warning (A6, confirmed).
- **D29. The flow keys are policy keys (2026-12-02).** Config owns their names, values and validation (§11.3). The branch app owns what they do. Strategies are `ff` or `rebase` only.
- **D30. Both name checks apply (2026-12-02).** A branch name must pass `branches.name_pattern` and its type's `format`.
- **D31. Branch references are limited to the flow's long-running branches (2026-12-02).** `branched_from` and `integrate_into` take `master`, `dev`, `release/<version>` or `support/<version>`.
- **D32. New types take the defaults for their class (2026-12-02).** A new topic type takes the topic defaults, and a new base branch takes the base defaults. Topic types integrate into `dev` by default.
- **D33. `tag` is a boolean (2026-12-02).** It is `true` for master, dev, support and release, and `false` for topic types.
- **D34. Git-flow rules are checked in pipeline preflight (2026-12-02).** Every state-changing command checks the rules against the flow values before it acts. A violation exits 2 and records nothing. The rules are: no direct commit to a long-running branch; a long-running branch moves only through the integrate action; no merge commit; a branch name passes both name checks; a topic branch is created from its `branched_from` and lives in its own worktree.
- **D35. Policy errors name the file and the reason (2026-12-02).** A malformed policy file is reported with its path and the decoder's reason, and with a line and column when the decoder gives them. Any other error names its key (§14).
- **D36. The assumptions of §21 are confirmed (2026-12-02).** A1 to A10 stand as stated there, and they are not open.
- **D37. `dev` starts from `master` (settled by the owner, 2026-12-04).** `dev`'s `branched_from` and `integrate_into` are both `master` (§11.3). `vf init` creates a missing `dev` from `master`.
- **D38. Policy file names (2026-12-04, exception to ADR-E12).** vf writes `vibeflow.json` for the user file and `.vibeflow.json` for the repository file. It also reads `vf.json`, `.vf.json` and `.config/vf.json`, because users already have files under the vibeflow names, and a user who renames a file to the vf name must still be read. When more than one of these names exists, the policy is a precondition error, as before.

## 21. Decided assumptions and risks

These defaults were confirmed on 2026-12-02 and stand as written.

- A1. Repository policy file shape: a top-level `"namespace"` string, a top-level `"locked"` list, and the key objects.
- A2. The namespace set in both `.git/config` and the repository file, with different values, is `{:precondition, _}`, exit 2.
- A3. A missing user file or a missing `.env` is no layer, not an error.
- A4. Unknown keys in a policy file are warnings. An unknown name with the namespace prefix is ignored silently.
- A5. `locked` applies to the `:local`, `:dotenv` and `:runtime` layers. The user file sits below the repository layer, so `locked` does not affect it.
- A6. `commit.message.agent` and `commit.message.assume_consent` are honoured from the user, local, `.env` and runtime layers. Only the repository layer is ignored. Confirmed (D28).
- A7. The namespace pattern is `^[a-z][a-z0-9]*$`.
- A8. `.env` parsing uses a small parser inside vf_config, so the app adds no dependency for it. The alternative is to reuse the parser of vf_repo, which would add a `vf_config` → `vf_repo` edge. This design chooses the first. It can be reconciled later.
- A9. The user file path is `$XDG_CONFIG_HOME/vibeflow.json` when that variable is set, otherwise `~/.config/vibeflow.json` on all three operating systems. On Windows, `~` means `%USERPROFILE%`.
- A10. The fingerprint covers resolved values only, not sources.

Risks:

- R1. The JSON decoder may not expose the error position (§14). The diagnostics requirement would then be a partial miss.
- R2. `vf git push` is refused in this build, so a push must run outside vf until it is built (D9).
- R3. Apps that take policy as an argument cannot be built until the pipeline and CLI designs define how they receive it.

## C03 spec: process and configuration brief

The rules below are the process and configuration rules that the Elixir build follows. The key table is in §11, and the branch-flow keys are in §11.3.

### Branch types and flow

- Long-running branches are `master` (type root), `dev` (type base), `support/<version>` (type support) and `release/<version>` (type release). `<version>` is a major version, optionally with a minor version (`v1` or `v1.2`).
- Topic types are `feature`, `bugfix`, `doc`, `chore`, `test`, `ci`, `nfr` and `refactor`. Their defaults are in §11.3.
- Additional base branches and topic types can be defined. A new base branch takes the base defaults, and a new topic type takes the topic defaults (D32).
- Every change starts from a type, a branch named `<prefix>/<slug>` and a worktree at `<repo_root>/worktrees/<branch>`.
- A branch name is valid only if it passes `branches.name_pattern` and the format of its type (D30). A name that fails validation is held, and a rename is requested.
- No commit is made directly on a long-running branch, local or remote (D34).
- A long-running branch changes only through a reviewed request, integrated by rebase or fast-forward. No merge commit is made (D29, D34).

These rules are checked in §11.3 of this file, in §9.6 of vf_interface.md, and by D29 to D34.

### Change steps

1. Create the branch and its worktree for a type and a topic of change, by a person or an AI agent.
2. Make the changes in the worktree.
3. Commit locally as often as needed.
4. Pass the quality gates.
5. Push the same branch to the remote.
6. Open a request from the branch into its integrate target: `dev`, `release/<version>` or `support/<version>`.
7. Integrate the request into that target by rebase or fast-forward, after the quality gate clears.
8. Delete the remote branch, the local branch and the local worktree.
9. Write a changelog entry for the change.
10. Record whether the change is a major (breaking), minor or patch change. The topic's `default_version_bump` (§11.3) is the default.

### Configuration reading and priority

- The configuration is read when a command starts. A change applies to the next command.
- The sources, from lowest to highest priority, are the defaults, the user file, the repository file, `.git/config`, `.env` and the runtime variables. The rank of each layer is in §6.
- If neither the repository file nor `.git/config` gives a namespace, the user file and the runtime variables do not apply (§8).
- A value written as `env:KEY` is read from `.env`, under `KEY` (§9).
