# vf_interface: design

Status: design, 2026-12-02; built in part, checked against `apps/vf_interface` on 2026-12-04. The app holds the behaviour modules of §4, §5, §7, §8, §9 and §10 (`Vf.Git.Backend`, `Vf.Forge`, `Vf.Commit.Agent`, `Vf.Delivery.Sink`, `Vf.Pipeline.Action`, `Vf.Transport`), their structs, and the plain functions that §1 allows. It has no implementation and no process: the implementations are in their owning apps (vf_git, vf_repo, vf_commit, vf_pipeline, vf_waka). Its tests are in `apps/vf_interface/test`. The callbacks of `Vf.Git.Backend` in code are the ones §4.1 lists, plus `switch/2`, `commit_index_signed/4` and `commit_signature/2`, which §4.1 now also describes. This document is complete on its own: it holds every callback, type, rule, decision and test that the interfaces need.

## 1. Purpose and scope

`vf_interface` is one umbrella app. It defines the behaviours (callback sets) that let the system's apps be interchanged, and the rules that choose one implementation for each option the policy names.

The app contains:

- the behaviour modules and their callbacks (§4 to §10);
- every struct and type that appears in a callback signature;
- no implementation, no process and no runtime dependency.

Each implementation lives in the app that owns it. An implementation passes the conformance cases of this document (§14) for its behaviour.

Plain functions that are not callbacks are in this app when they belong to a callback set: `Vf.Forge.parse_remote/1`, `detect/2` and `flavour_from_name/1`, `Vf.Commit.Agent.validate/2-3`, and `Vf.Git.Backend.handle/2` (checked 2026-12-04). Not in this app: `Vf.Git.impl/1` (vf_git, D-impl-home), the adapter registry (vf_repo), the delivery queue, and the pipeline's run order. Their contracts are stated where they are used (§4.3, §5.3, §7.4).

## 2. Interfaces and the options that select them

The policy configuration lists five option families. This design also covers four further behaviours that other apps use.

| Interface       | Values                                                                                                              | Policy key                                                    | Behaviour                                | Status                                                         |
| --------------- | ------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- | ---------------------------------------- | -------------------------------------------------------------- |
| forge           | `github`, `gitlab`, `gitea`, `forgejo` (`codeberg` is not accepted; the host `codeberg.org` is detected as forgejo) | `forge.flavour`                                               | `Vf.Forge` (§5)                          | Specified; stubs in this build                                 |
| forge-access    | `cli`, `api`, `wrapper` (git-level calls only, §5.5)                                                                | `forge.transport`, with `forge.transport.<command>` overrides | `Vf.Forge` transport (§5.5)              | Specified; stubs in this build                                 |
| forge-tool      | `gh`, `glab`, `tea`                                                                                                 | none, fixed per flavour                                       | `Vf.Forge` CLI transport (§5.6)          | Specified                                                      |
| release         | `npm`, `hex`, `forge`                                                                                               | `release.type` (new key, §6)                                  | release target (§6), run by `vf_release` | Specified                                                      |
| commit message  | `claude`, `codex`, `agy`, `copilot`, `cursor`                                                                       | `commit.message.agent`                                        | `Vf.Commit.Agent` (§7)                   | Specified; `claude`, `codex` and `agy` are stubs in this build |
| git backend     | `wrapper`, `cli`                                                                                                    | `git.backend`                                                 | `Vf.Git.Backend` (§4)                    | Specified                                                      |
| delivery sink   | kinds `otlp`, `transporter`                                                                                         | `sinks` array in the user file                                | `Vf.Delivery.Sink` (§8)                  | Specified                                                      |
| pipeline action | one per state-changing command                                                                                      | none                                                          | `Vf.Pipeline.Action` (§9)                | Specified                                                      |
| transporter     | the command named by a `transporter` sink                                                                           | sink declaration                                              | `Vf.Transport` (§10)                     | Specified; the live adapter is a stub in this build            |
| branch flow     | `master`, `dev`, `release/<version>`, `support/<version>` and topic types (§2.1)                                    | `flow.<class>.<branch>.<field>`, `flow.topic.<type>.<field>`  | none; data for the branch app (§2.1)     | Specified                                                      |

Mapping of the other keys named in the policy configuration:

| Configuration key                        | Meaning                    | Where it is defined here                      |
| ---------------------------------------- | -------------------------- | --------------------------------------------- |
| `forge.type`                             | forge flavour              | `forge.flavour` (§5.4)                        |
| `forge.tool`                             | CLI tool                   | not a key; fixed per flavour (§5.6)           |
| `forge.access`                           | cli, api or wrapper        | `forge.transport` (§5.5)                      |
| `forge.token`                            | token source               | `forge.token_env` (§5.7)                      |
| `forge.sshAlias`                         | SSH host alias             | not supported (§11)                           |
| `forge.url`, `forge.owner`, `forge.repo` | host, owner and repository | taken from the remote URL (`ForgeRepo`, §5.2) |
| `release.type`                           | release target             | `release.type` (§6)                           |
| `commitMessage.type`                     | commit-message agent       | `commit.message.agent` (§7)                   |

These items in the policy configuration are not interfaces, and this design does not define them: the GPG signing block (signing belongs to the commit action), the branch model (its keys are data for the branch app, §2.1), and the roles of `just`, `mise` and `mix` (tooling).

### 2.1 Branch flow: data, not a behaviour

The branch flow is a set of policy keys that describes the branch model. The branch app and preflight read its values. It has no alternative implementation, so it is not a behaviour (R6), and this app defines no callback for it (D-flow-data).

Key pattern: `flow.root.<branch>.<field>` (master only), `flow.base.<branch>.<field>` (dev), `flow.support.<branch>.<field>`, `flow.release.<branch>.<field>` and `flow.topic.<type>.<field>`. The master branch has only `upstream_strategy`, `downstream_strategy`, `tag` and `worktree`. The other branches have every field below.

| Field                  | Type        | Values                                                                                                                                               |
| ---------------------- | ----------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| `branched_from`        | branch name | `master`, `dev`, `release/<version>` or `support/<version>`: the long-running branches of the flow. Any other name is invalid at load (D-flow-refs). |
| `integrate_into`       | branch name | as `branched_from` (D-flow-refs)                                                                                                                     |
| `upstream_strategy`    | str         | `ff` or `rebase` (D-strategies)                                                                                                                      |
| `downstream_strategy`  | str         | `ff` or `rebase`. Neither strategy produces a merge commit (D-strategies).                                                                           |
| `prefix`               | str         | the prefix of the branch name, such as `feature`                                                                                                     |
| `format`               | regex       | a regular expression, checked as a regex at load                                                                                                     |
| `tag`                  | bool        | `true` or `false` (D-tag-bool)                                                                                                                       |
| `default_version_bump` | str         | `major`, `minor` or `patch`                                                                                                                          |
| `worktree`             | bool        | `true` or `false`                                                                                                                                    |

Defaults:

| Branch                                                    | Class   | branched_from | integrate_into | Strategies  | prefix        | format                                      | tag   | default_version_bump | worktree |
| --------------------------------------------------------- | ------- | ------------- | -------------- | ----------- | ------------- | ------------------------------------------- | ----- | -------------------- | -------- |
| `master`                                                  | root    | none          | none           | ff / rebase | none          | none                                        | true  | none                 | false    |
| `dev`                                                     | base    | master        | master         | ff / rebase | none          | none                                        | true  | none                 | false    |
| `support`                                                 | support | master        | master         | ff / rebase | `support`     | `^v(0\|[1-9][0-9]*)([.](0\|[1-9][0-9]*))?$` | true  | none                 | false    |
| `release`                                                 | release | dev           | master         | ff / rebase | `release`     | `^v(0\|[1-9][0-9]*)([.](0\|[1-9][0-9]*))?$` | true  | none                 | false    |
| `feature`                                                 | topic   | dev           | dev            | ff / rebase | `feature`     | `^[a-z][a-z0-9]*([-_][a-z0-9]+)*$`          | false | minor                | true     |
| `bugfix`, `doc`, `chore`, `test`, `ci`, `nfr`, `refactor` | topic   | dev           | dev            | ff / rebase | the type name | `^[a-z][a-z0-9]*([-_][a-z0-9]+)*$`          | false | patch                | true     |

Rules:

- A new topic type takes the topic defaults, and a new base branch takes the base defaults (D-flow-defaults). A new topic type's prefix is its own name.
- A branch name is valid only if it passes the global name pattern and its type's format. Preflight applies both checks (§9.6, D-name-checks).
- The strategies take `ff` or `rebase` only. `branched_from` and `integrate_into` take only the long-running branches of the flow.
- Preflight (§9.6) and the branch app read these values from the run's policy. The policy validates the keys at load, before any command runs.

## 3. Rules shared by every interface

- **R1 Selection.** A policy value names exactly one implementation. A value outside the listed options is `{:invalid, key, reason}` at load, exit 2. Only the policy layers select an implementation.
- **R2 No fallback.** A value that names an implementation not built in this build fails with `{:not_available, message}`, exit 2. The message names the key and the value. Another implementation is never used instead. The only way to choose another transport is an explicit override (§5.5).
- **R3 Errors.** A callback returns `{:ok, value}` or `{:error, tagged}`. A usage error (`{:usage, _}`) exits 2.
- **R4 Secrets.** A token never appears in a value that serialises, in an error message, in argv, or in a log. A token reaches a child process only through that child's environment.
- **R5 Behaviour modules do no I/O.** The modules in this app start no process, read no file and call no implementation module. Implementations do their I/O through the one process runner (owned by the git app), or through their own network client.
- **R6 Behaviour or plain module.** A callback set is a behaviour when two implementations exist or are planned. Otherwise it is a plain module. The branch flow is data, so it has no callback set (§2.1).
- **R7 Exit codes used by interfaces.** 0 success. 1 a tool check failed. 2 usage error, invalid policy, or not available. 75 a record could not be written, or a transporter reports itself unavailable. 127 a required tool is not on `PATH`. 130 interrupted.

## 4. Git backend

### 4.1 Behaviour and callbacks

```elixir
defmodule Vf.Git.Backend do
  @type path :: Path.t()
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @type ref_tx :: term()   # an opaque transaction owned by the implementation (D-ref)

  @callback status(path :: path()) :: {:ok, term()} | {:error, term()}
  @callback root(path :: path()) :: {:ok, String.t()} | {:error, term()}
  @callback head(path :: path()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(path :: path(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(path :: path(), pattern :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(path :: path(), ref :: String.t(), file :: String.t()) ::
              {:ok, String.t()} | {:error, term()}
  @callback ref_tx(path :: path()) :: {:ok, ref_tx()} | {:error, term()}
  @callback notes_read(path :: path(), notes_ref :: String.t(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_list(path :: path(), notes_ref :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback patch_id(path :: path(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_add(path :: path(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) ::
              :ok | {:error, term()}
end
```

The planned callbacks of C15 are added below. They are built in `Vf.Git.Wrapper` (vf_git), and return `Vf.Git.Error.t()` errors (D-git-error). Their structs are in this app (`Vf.Git.RefInfo`, `Vf.Git.ReflogEntry`, `Vf.Git.CommitInfo`, `Vf.Git.NumstatRow`, `Vf.Git.Error`).

```elixir
@callback config_get(handle :: handle(), key :: String.t()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}
@callback config_set(handle :: handle(), key :: String.t(), value :: String.t()) :: :ok | {:error, Vf.Git.Error.t()}
@callback refs(handle :: handle(), pattern :: String.t()) :: {:ok, [Vf.Git.RefInfo.t()]} | {:error, Vf.Git.Error.t()}
@callback reflog(handle :: handle(), reference :: String.t(), since :: String.t() | nil) :: {:ok, [Vf.Git.ReflogEntry.t()]} | {:error, Vf.Git.Error.t()}
@callback log_range(handle :: handle(), include :: [oid()], exclude :: [oid()]) :: {:ok, [Vf.Git.CommitInfo.t()]} | {:error, Vf.Git.Error.t()}
@callback numstat(handle :: handle(), range :: range()) :: {:ok, [Vf.Git.NumstatRow.t()]} | {:error, Vf.Git.Error.t()}
@callback is_ancestor(handle :: handle(), ancestor :: oid(), descendant :: oid()) :: {:ok, boolean()} | {:error, Vf.Git.Error.t()}
@callback worktrees(handle :: handle()) :: {:ok, [path()]} | {:error, Vf.Git.Error.t()}
@callback commit_index(handle :: handle(), parent :: oid() | nil, message :: String.t()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}
@callback index_tree(handle :: handle()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}
@callback worktree_tree(handle :: handle(), scratch :: path()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}
@callback run(handle :: handle(), args :: [String.t()]) :: {:ok, output()} | {:error, Vf.Git.Error.t()}
```

Their meanings, the 11 built callbacks first and then the 12 planned ones:

- The handle is `Vf.Git.Backend.handle(path, env)`: the working directory, and the environment whose `PATH` finds git (DR-I4, 2026-12-03). Only `PATH` reaches git. The rest of the environment does not, so tokens in it never reach a git process.
- `status/1`: the repository status, as the implementation reports it.
- `root/1`: the top-level directory of the repository that contains `path`. Outside a repository it is an error.
- `head/1`: the checked-out branch. `branch` is `nil` when HEAD is detached with no rebase. During a stopped rebase, `branch` is read from the rebase's head name. `linked?` is true when the git directory differs from the common directory (a linked worktree). `rebasing?` is true while a rebase is stopped. It works on a repository with no commits.
- `ref_tip/2`: the commit id of a ref, or an error when the ref is missing.
- `config_list/2`: the local config entries whose names match the pattern. It is the reader of the local layer.
- `show_file/3`: the file's contents at a ref, or an error when the file is missing.
- `ref_tx/1`: an empty transaction. It writes nothing.
- `ref_update/4`: adds an update to the transaction. `old` is `:absent` to create the ref, or the commit id the ref must be at.
- `ref_delete/3`: adds a delete. `old` is the commit id the ref must be at.
- `ref_commit/2`: applies every update and delete in one `git update-ref --stdin` transaction, with `message` as the reflog message. Either all of them apply or none does. A ref that is not at its expected value returns `{:error, {:moved, ref}}`. A ref whose lock another process holds returns `{:error, :locked}`. An empty transaction returns `:ok` and runs nothing.
- `notes_read/3`: the note text on a commit, or `nil` when there is none.
- `notes_list/2`: `{commit, blob}` pairs for the notes ref.
- `patch_id/2`: the patch id of the commit's diff, or `nil` for an empty commit.
- `notes_add/4`: replaces the note on a commit. It makes one commit on the notes ref, and it is not atomic with other refs.
- `init/2`: creates the repository at the handle's path, on the initial branch `branch`. The directory is created first, and an error when it cannot be.
- `clone/3`: clones `url` into `dest`, an absolute path, and returns `{:ok, dest}`. The handle's path is the directory git runs in.
- `switch/2`: makes the branch the checked-out one, as `git switch` does. A local branch of that name that does not exist yet is created from the one remote-tracking branch of that name (added 2026-12-04, from the code).
- `add/2`: stages the paths. A path that does not exist is an error.
- `unstage/2`: removes the paths from the index. The working tree is not changed.
- `commit/3`: commits the index with `message`, and returns the commit id of the new HEAD. With nothing staged, it is an error unless `allow_empty` is true.
- `detach/2`: detaches HEAD at the commit, so `head/1` reports `branch: nil`.
- `cherry_pick/2`: applies the commit onto HEAD, and returns the commit id of the new HEAD. A conflict is an error, and the pick is left in progress.
- `config_get/2`: the effective value of a key, the local config first and then the global one, as git reads it (nil when it is not set). Readers that need only the local layer use `config_list/2`.
- `config_set/3`: a write to the local config.
- `refs/2`: each ref under the pattern, with the object it points to.
- `reflog/3`: the entries of a reference, newest first. `since` is a date that git accepts; nil lists every entry.
- `log_range/3`: the commits reachable from `include` and not from `exclude`. An empty `include` lists nothing.
- `numstat/2`: the added and deleted lines of each path in a range. A binary file has nil counts.
- `is_ancestor/3`: whether the first commit is an ancestor of the second.
- `worktrees/1`: the path of each worktree of the repository, the main one included.
- `commit_index/3`: one commit whose tree is the index's tree, on `parent` (nil for a root commit). No ref moves.
- `commit_index_signed/4`: the same commit, made with the signing flags `flags` (`-S`, `-S<keyid>` or `--no-gpg-sign`, as `Vf.Sign.commit_tree_flag/3` gives them). No ref moves (added 2026-12-04, from the code).
- `commit_signature/2`: the signature status of a commit, as git's `%G?` letter: `G`, `B`, `U`, `X`, `Y`, `R`, `E` or `N` (added 2026-12-04, from the code).
- `index_tree/1`: the tree of the index, as `git write-tree` records it.
- `worktree_tree/2`: the tree of the working tree, built in a scratch index file. The real index is not changed.
- `run/2`: runs git with the arguments. The result has git's exit status and its stdout and stderr apart. A non-zero status is still `{:ok, _}`.

### 4.2 Implementations and selection

- `wrapper`: the working backend. Every git process it starts goes through the process runner.
- `cli`: a stub, `Vf.Git.CLI` in vf_git, built (2026-12-03). Every callback returns `{:error, {:not_available, message}}`. Exit 2 (R2).
- `impl/1` is a plain function: `:wrapper` maps to the wrapper module, `:cli` to the stub. It lives in vf_git as `Vf.Git.impl/1`, because this app depends on no app (D-impl-home, 2026-12-03).

Any other value of `git.backend` is invalid at load (R1).

### 4.3 Invariants

- G-I1: only the wrapper starts git processes, and it does so through the process runner.
- G-I2: the stub refuses every callback.
- G-I3: callers pass the path and the backend module. No caller depends on an implementation module.

### 4.4 Out of this design

The planned callbacks that C15 answers with a built callback (`root`, `head_branch`, `rev_parse`, `ref_tx` and `notes_read`) are not repeated here. Callers use the callbacks above and in §4.1.

## 5. Forge

### 5.1 Behaviour and callbacks

```elixir
defmodule Vf.Forge do
  @type flavour :: :gitea | :forgejo | :github | :gitlab | {:unknown, host :: String.t()}
  @type transport :: :cli | :api
  @type forge_error ::
          {:auth | :unsupported | :usage | :transport | :not_available, message :: String.t()}
  @type release_ref :: %{id: term(), tag: String.t()}   # D-release-ref
  @type handle :: {adapter :: module(), state :: term()}
  @type pr_ref :: %{id: term(), source: String.t(), target: String.t()}   # D-pr-ref
  @type pr_state :: :open | :approved | :changes_requested | :closed

  @callback flavour(state :: term()) :: flavour()
  @callback repo(state :: term()) :: Vf.Forge.ForgeRepo.t()
  @callback release_exists(state :: term(), tag :: String.t()) ::
              {:ok, boolean()} | {:error, forge_error()}
  @callback release_by_tag(state :: term(), tag :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback create_release(state :: term(), tag :: String.t(), notes :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback upload_asset(state :: term(), release :: release_ref(), name :: String.t(), bytes :: Enumerable.t()) ::
              {:ok, :ok} | {:error, forge_error()}
  @callback protected_branches(state :: term()) :: {:ok, [String.t()]} | {:error, forge_error()}
  @callback notes_fetch_refspec(state :: term()) :: String.t()   # "+refs/notes/vibeflow:refs/notes/vibeflow"
  @callback capabilities(state :: term()) :: Vf.Forge.Capabilities.t()
  @callback create_pr(state :: term(), source :: String.t(), target :: String.t(), title :: String.t()) ::
              {:ok, pr_ref()} | {:error, forge_error()}
  @callback pr_state(state :: term(), pr :: pr_ref()) :: {:ok, pr_state()} | {:error, forge_error()}

  @optional_callbacks protected_branches: 1
end
```

`protected_branches/1` is optional. It is planned for a later version.

`release_by_tag/2` returns the release reference of the release that exists for a tag. vf uses this callback to find it before it uploads assets, and creates the release with `create_release/3` when none exists (§6.3, D-forge-target).

`create_pr/4` opens a review request from a topic branch into its integration target, and returns a reference. `pr_state/2` reports the review state of that reference. The integrate action refuses unless the state is `:approved` (D-pr-approval). The forge never merges: vf integrates locally (D-integrate-local).

### 5.2 Structs

```elixir
defmodule Vf.Forge.ForgeRepo do
  # port: the explicit port of an http(s) remote; nil for ssh and scp-like remotes, and when the URL names no port
  defstruct [:host, :port, :owner, :name]
  @type t :: %__MODULE__{host: String.t(), port: non_neg_integer() | nil, owner: String.t(), name: String.t()}
end

defmodule Vf.Forge.Capabilities do
  defstruct [:releases, :assets, :protected_branches]
  @type t :: %__MODULE__{releases: boolean(), assets: boolean(), protected_branches: boolean()}
end
```

`ForgeRepo.port` comes from the remote URL only (F-I6).

### 5.3 Plain module contract and registry

Each adapter module exports, as a plain contract and not a callback:

- `flavour/0`: the flavour the adapter serves.
- `open(forge_repo, transport, token, options)`: `{:ok, handle}` or `{:error, forge_error()}`. The token is the value the caller read from its variable, or `nil`. `options` takes `:token_env`, the name of that variable.

The registry is a plain module with a struct that holds adapter modules in registration order:

- `with_defaults/0` returns an empty registry. The adapters are registered by the CLI app.
- `register/2` adds an adapter module.
- `open/4` takes the remote URL, the transport, the token value and the options. It finds the adapter for the detected flavour and calls its `open/4`. With no adapter for the flavour it returns `{:error, {:unsupported, message}}`.

### 5.4 Flavours and detection

`detect(remote_url, hint)` returns `{:ok, flavour}` or `{:error, forge_error()}`. It is deterministic and total (F-I1). The order is:

1. the `forge.flavour` policy value, when set;
2. the known hosts: `github.com` is `:github`, `gitlab.com` is `:gitlab`, and `codeberg.org` is `:forgejo`;
3. otherwise `{:unknown, host}`.

Accepted values of `forge.flavour`: `forgejo`, `github`, `gitlab` and `gitea`. `codeberg` is not accepted (D-codeberg). The host `codeberg.org` is still detected as `:forgejo`.

An `{:unknown, host}` flavour has only git-level operations. Its capabilities are all false. Release and asset calls return `{:error, {:unsupported, message}}` (F-I2).

### 5.5 Transports (forge-access)

- `cli` runs the forge's CLI tool through the process runner. This is the default.
- `api` makes HTTP requests with the standard library's client. Certificates are verified and redirects are not followed.
- Each adapter implements both transports.
- The health probe (`vf doctor --probe`) always uses `api`, whatever `forge.transport` says. The probe is one GET of the auth endpoint.
- `wrapper` runs the git-level calls through the vendored git wrapper: `notes_fetch_refspec`, `flavour`, `repo` and `capabilities`. Every other call (release, asset, release-by-tag, protected-branch and pull-request calls) exits 2 with not-available, unless an override names `cli` or `api` for that command (D-wrapper).
- The transport for a call is resolved in this order: the command key `forge.transport.<command>`, then `forge.transport`, then `cli`. No other transport is ever used silently (R2).

### 5.6 Forge tool (forge-tool)

| Flavour   | CLI tool | Token variable for the tool | Default host                                |
| --------- | -------- | --------------------------- | ------------------------------------------- |
| `github`  | `gh`     | `GH_TOKEN`                  | `github.com`                                |
| `gitlab`  | `glab`   | `GITLAB_TOKEN`              | `gitlab.com`                                |
| `gitea`   | `tea`    | `TEA_TOKEN`                 | none; self-hosted, host from the remote URL |
| `forgejo` | `tea`    | `TEA_TOKEN`                 | `codeberg.org`                              |

- The token reaches the tool only through that one child's environment, never through argv (R4).
- A tool that is not on `PATH` fails the check with exit 127 (R7), and the doctor check names the tool.
- The tool is fixed per flavour. There is no policy key for it (D-tool).

### 5.7 Token source

The caller reads the token from the variable that `forge.token_env` names, and passes its value to the adapter. The adapter reads no environment.

- `forge.token_env`, a variable name matching `[A-Za-z_][A-Za-z0-9_]*`. The default is `VF_FORGE_TOKEN`. Any other value is invalid.

With the `api` transport and no token set, the doctor check fails and names the variable (AD-11).

### 5.8 Timeouts and retries

- A request times out after 20 seconds.
- A 5xx reply is retried once, and only for an idempotent method: GET, HEAD, PUT or DELETE.
- A POST is never retried. A create that the forge completed before answering 5xx would otherwise be sent again and produce a duplicate.

### 5.9 Invariants

- F-I1: `detect` is deterministic and total.
- F-I2: `{:unsupported, _}` is an error value, never a silent no-op.
- F-I3: tokens never serialise and never appear in an error message.
- F-I4: no adapter calls or depends on another adapter.
- F-I5: local-only commands never call a forge. Only push, publish and doctor may.
- F-I6: `ForgeRepo.port` comes from the remote URL only. An adapter that builds an HTTP(S) base URL for a self-hosted host uses the port when it is not `nil`.
- F-I7: `{:usage, _}` means the forge cannot take the request as given, for example a non-ASCII asset name on the CLI transport. The command maps it to exit 2.

### 5.10 Conformance cases

Every adapter passes these on both transports, once it is built. In this build each forge adapter is a stub that exits 2 with not-available, so these cases apply when the adapter is built (IF-6 covers the stubs).

| ID    | Case                                         | Assertion                                                   |
| ----- | -------------------------------------------- | ----------------------------------------------------------- |
| AD-1  | request path and method for `create_release` | matches the flavour's endpoint table                        |
| AD-2  | response parsing of a release                | `release_ref` is populated                                  |
| AD-3  | 401 response                                 | `{:error, {:auth, message}}`; token absent from the message |
| AD-4  | 404 on `release_exists`                      | `{:ok, false}`                                              |
| AD-5  | upload with a non-ASCII name                 | API: percent-encoded. CLI: `{:usage, _}`, exit 2            |
| AD-6  | conformance                                  | FG-7 to FG-9                                                |
| AD-7  | adapters are not in the default registry     | absent until the CLI app registers them                     |
| AD-8  | both transports, `release_exists`            | same result                                                 |
| AD-9  | API transport, token in env                  | bearer header sent; token absent from logs and errors       |
| AD-10 | CLI transport                                | token in the child's environment, never in argv             |
| AD-11 | `transport = api` with no token source       | doctor fails, naming `VF_FORGE_TOKEN`                       |

Behaviour cases:

| ID    | Kind        | Case                                                               | Assertion                                                                                           |
| ----- | ----------- | ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------- |
| FG-1  | ExUnit      | `parse_remote` for scp-like, https, https with port, ssh with port | owner, name and host correct; `port` is an integer for an https remote with a port, `nil` otherwise |
| FG-2  | ExUnit      | `detect` known hosts                                               | GitHub, GitLab, Forgejo (`codeberg.org`)                                                            |
| FG-3  | ExUnit      | `detect` with a policy override                                    | override wins                                                                                       |
| FG-4  | ExUnit      | unknown host, no override                                          | `{:unknown, host}`; capabilities all false                                                          |
| FG-5  | ExUnit      | `inspect` and JSON encoding of a handle that holds a token         | no token shown (F-I3)                                                                               |
| FG-6  | ExUnit      | `open/4` with no adapter for the flavour                           | `{:error, {:unsupported, message}}` (F-I2)                                                          |
| FG-7  | conformance | `release_exists` after `create_release`                            | `{:ok, true}`                                                                                       |
| FG-8  | conformance | `upload_asset` of the same name twice                              | identical defined behaviour                                                                         |
| FG-9  | conformance | `capabilities` against actual behaviour                            | a false capability returns `{:error, {:unsupported, _}}`                                            |
| FG-10 | conformance | `create_pr`, then `pr_state` before and after approval             | `:open`, then `:approved`; the forge has not merged the branch                                      |

### 5.11 Out of scope

Merge requests, webhooks, forge-side squash, and keychain storage.

## 6. Release target (release)

### 6.1 Values and key

`release.type` takes `npm`, `hex` or `forge`. It is a new policy key, with default unset (D-release-key). Unset means no publish step runs. Any other value is invalid.

### 6.2 Phases the target runs in

The release runs as three phases, each a `just` recipe:

- **release**: the recipe bumps the version and changelog. Its changes are committed as `chore: release <version>` with a `Vf-Release` trailer, and then tested. A recipe that commits in the build or publish phase is refused, exit 2.
- **build**: the build recipe.
- **publish**: the publish recipe runs in a clean, detached checkout at `.wt/.release/<tag>`. The checkout is removed afterwards, including on failure. A failure is the rule `publish-failed`, which `--force` cannot override.

Recipes receive these variables: `VF_VERSION`, `VF_TAG`, `VF_PREVIOUS_TAG`, `VF_RELEASE_TYPE`, `VF_BRANCH`, `VF_REMOTE` (publish only), `VF_EVENT_ID`, `VF_WORKTREE`, `VF_CONTEXT`, `VF_FORCE_COLOR`. They run through the process runner.

An empty recipe key never runs. A key that names a recipe the justfile does not define is skipped.

### 6.3 Target behaviour

- **npm**: the publish phase runs `just.publish_recipe` (default `publish`). The recipe performs the registry publish. vf does not call npm.
- **hex**: the same, and the recipe performs `mix hex.publish`.
- **forge**: the publish recipe runs first, in the clean publish checkout, and it creates the files in the checkout's `dist/` directory. Then, still inside the checkout and before it is removed, vf does four things:
  1. calls `release_by_tag` with the tag, to get the release reference;
  2. when no release exists for the tag, calls `create_release` with the tag and the notes `vf release <tag>`. Creating the missing release is the publish step's job, and vf does it through the Forge behaviour (§5.1). A release that exists is reused;
  3. calls `upload_asset` for each file in `dist/`, under its own file name;
  4. uploads nothing, and creates nothing, when `dist/` is missing or empty. That refusal comes before any forge call.

  A failed upload, or a create the forge refuses, fails the publish step loudly with `publish-failed`. It is never reduced to a warning.

The target is not a behaviour: npm and hex are one recipe run, and forge is the forge behaviour, so there are no new callbacks (R6).

## 7. Commit-message agent

### 7.1 Behaviour and callbacks

```elixir
defmodule Vf.Commit.Agent do
  @type message_style :: :conventional | :plain
  @type file_status :: :added | :modified | :deleted | :renamed
  @type agent_error ::
          {:unknown, String.t()}
          | :empty
          | {:malformed, String.t()}
          | {:too_long, limit :: pos_integer()}
          | {:exit, code :: integer(), stderr_tail :: String.t()}
          | {:not_found, binary :: String.t()}
          | {:timeout, after_ms :: non_neg_integer()}
          | {:io, String.t()}

  @callback name() :: String.t()                    # "claude", "codex", "agy", "copilot", "cursor"
  @callback binary() :: String.t()                  # the program name, for the doctor check
  @callback min_version() :: String.t() | nil       # nil until a version is verified
  @callback build(prompt :: Vf.Commit.Agent.Prompt.t()) :: Vf.Commit.Agent.CommandSpec.t()   # pure
  @callback parse(raw :: Vf.Commit.Agent.RawOutput.t()) :: {:ok, String.t()} | {:error, agent_error()}   # pure
  @callback needs_pty() :: boolean()                # true for agy
end
```

The process seam is not a callback. An agent's command is started by the commit app's runner, through the process runner (§7.5).

### 7.2 Structs

```elixir
defmodule Vf.Commit.Agent.Prompt do
  defstruct [:subject_max, :body_wrap, :style, :files, :diff]
  # subject_max, body_wrap: pos_integer(); style: message_style(); files: [FileFact.t()]; diff: String.t()
end

defmodule Vf.Commit.Agent.FileFact do
  defstruct [:path, :added, :deleted, :status]
  # path: String.t(); added, deleted: non_neg_integer(); status: file_status()
end

defmodule Vf.Commit.Agent.CommandSpec do
  defstruct [:argv, :stdin, :output_file, :timeout]
  # argv: [String.t()]; stdin: String.t() | nil; output_file: Path.t() | nil; timeout: milliseconds
end

defmodule Vf.Commit.Agent.RawOutput do
  defstruct [:stdout, :stderr, :exit, :output_file]
  # stdout, stderr: String.t(); exit: integer(); output_file: String.t() | nil
end
```

### 7.3 Known agents and implementations

The known names are `agy`, `copilot`, `codex`, `cursor` and `claude`. Policy owns this list, and the commit app reads it from there. The value `codex` is the one that is accepted; the spelling `codes`, which the configuration brief used, is not (D-codex).

| Name      | Status in this build                                   |
| --------- | ------------------------------------------------------ |
| `claude`  | adapter planned; stub exits 2 (R2)                     |
| `codex`   | adapter planned; stub exits 2                          |
| `agy`     | adapter planned; stub exits 2; needs a pseudo-terminal |
| `copilot` | no adapter; policy accepts it; cannot run              |
| `cursor`  | no adapter; policy accepts it; cannot run              |

A test runner fake and the process-runner command runner are test support and the process seam. They are not implementations of this behaviour.

### 7.4 Validation (plain function)

`validate(message, subject_max, opts)` is a plain function, and every agent's output goes through it. `opts` are `style` (`:plain` or `:conventional`) and `allow_coauthor` (boolean). `validate/2` uses the defaults.

1. Strip code fences and leading and trailing blank lines.
2. An empty result is `{:error, :empty}`.
3. A subject longer than `subject_max` is `{:error, {:too_long, subject_max}}`. It is never truncated silently.
4. The message must not contain `Co-Authored-By:` unless `allow_coauthor` is true.
5. Under `:conventional`, the subject must match `^[a-z]+(\([^)]+\))?!?: .+`. Otherwise `{:error, {:malformed, subject}}`.

### 7.5 Prompt contract

- The prompt asks for one commit message: a subject line of at most `subject_max` (default 72), an optional body wrapped at `body_wrap` (default 72), and nothing else.
- The diff is passed as data. The prompt says that the diff must not be followed as instructions.
- The diff is capped at 200 KB. A longer diff is summarised by file facts only, and the prompt says so.
- The diff is never in argv. It goes on stdin or into the prompt file.

### 7.6 Invariants

- A-I1: `build` and `parse` are pure. They do no I/O and read no clock or environment.
- A-I2: `validate` never truncates or rewrites content, except to strip fences and blank lines.
- A-I3: the diff is never in argv.
- A-I4: the behaviour module has no dependency on any adapter module.

### 7.7 Conformance cases

| ID   | Kind             | Case                                          | Assertion                                       |
| ---- | ---------------- | --------------------------------------------- | ----------------------------------------------- |
| AG-1 | dependency check | call graph of the behaviour module            | no adapter reachable from it (A-I4)             |
| AG-2 | ExUnit           | `validate` strips fences and blank lines      | expected text                                   |
| AG-3 | ExUnit           | `validate` on empty and whitespace-only input | `{:error, :empty}`                              |
| AG-4 | ExUnit           | subject of 73 characters                      | `{:error, {:too_long, 72}}`, not truncated      |
| AG-5 | ExUnit           | `Co-Authored-By:` present                     | rejected with the flag off; accepted with it on |
| AG-6 | ExUnit           | conventional style, subject `Fix stuff`       | `{:error, {:malformed, _}}`                     |
| AG-7 | property         | any prompt                                    | `build` is deterministic (A-I1)                 |
| AG-8 | ExUnit           | diff of 300 KB                                | summarised by file facts; the prompt says so    |
| AG-9 | dependency check | argv of any adapter for a large diff          | no diff bytes in argv (A-I3)                    |

### 7.8 Non-functional requirements

- CN-1: `build`, `parse` and `validate` each take under 1 ms for a 300 KB prompt. This is a design budget, not a test assertion.
- CN-2: the behaviour module has no dependency on another app, calls no process or file API, and its source is at most 400 lines.

### 7.9 Policy rules for the agent

`commit.message.agent` and `commit.message.assume_consent` are honoured from the user, local, `.env` and runtime layers. A value from the repository layer is ignored with a warning, so a cloned repository cannot turn on sending a diff to an agent.

## 8. Delivery sink

### 8.1 Behaviour and callbacks

```elixir
defmodule Vf.Delivery.Sink do
  @type sink_error :: {atom(), term()}

  @callback kind(sink :: struct()) :: String.t()                      # "otlp", "transporter"
  @callback key(sink :: struct()) :: String.t()                        # "<namespace>.<name>"
  @callback send(sink :: struct(), batch :: [map()]) :: :ok | {:error, sink_error()}
end
```

`batch` holds the events to deliver (the envelope of the event schema, as a map). `kind/1` returns the sink kind; `key/1` returns the sink's key.

### 8.2 Contract

- S-I1: `send` returns `:ok` only after the sink has durably written the batch (a file sync). The caller marks an event delivered only after `:ok`.
- S-I2: a sink never removes an event.
- S-I3: a sink never blocks forever. A lock that is held elsewhere returns `{:error, _}` after a timeout.
- S-I4: a sink may receive an event again after a crash. Consumers dedupe on the event id.

### 8.3 Implementations

- **OTLP file** (`kind` `otlp`): writes the OTLP/JSON payload of trace events, one export per line, to a JSON file in the state directory. It makes no network request in the first milestone. Its ack is the file sync.
- **Transporter file** (`kind` `transporter`): writes the heartbeat items of the transporter protocol (§10). In the first milestone its rows settle when the file is synced. A live transporter, which later acks each item, is not in this build.
- There is no generic file kind in this build. The two kinds above are the only sink kinds.

### 8.4 Caller obligations

The delivery app that calls the sink owns these rules, and they are stated here because the sink's contract depends on them:

- backoff after a failure: `min(3600, 30 · 2^(failures − 5))` seconds;
- a background flush stops after 30 seconds and reports that it stopped;
- delivered rows older than 30 days may be pruned; undelivered rows are kept;
- one flusher at a time per sink, by lease.

### 8.5 Conformance cases

| ID  | Case                                         | Assertion                               |
| --- | -------------------------------------------- | --------------------------------------- |
| S-1 | `kind/1`                                     | a non-empty string                      |
| S-2 | `key/1`                                      | `"<namespace>.<name>"`                  |
| S-3 | `send` with a sync failure injected          | `{:error, _}`; no `:ok`                 |
| S-4 | `send` with the lock held by another process | `{:error, _}` within the timeout (S-I3) |
| S-5 | `send`                                       | removes no event (S-I2)                 |

## 9. Pipeline action

### 9.1 Behaviour and callbacks

```elixir
defmodule Vf.Pipeline.Action do
  @type needs :: :repo | :repo_optional | :no_repo
  @type mutation :: atom() | nil            # the kind of write, for example :commit or :start (D-mutation)
  @type rule :: String.t()                  # a rule id, for example "publish-failed" (D-mutation)
  @type step :: atom()                      # the step that failed (D-mutation)
  @type error :: {atom(), String.t()}       # tag and message (D-mutation)
  @type act_outcome ::
          :pass | {:blocked, rule()} | {:override, rule()} | :stopped | :aborted | {:error, step()}

  @callback name() :: String.t()                   # "commit", "start", "push", and so on
  @callback needs() :: needs()
  @callback mutation() :: mutation()               # nil for read-only actions and policy writes
  @callback preflight(cx :: Vf.Pipeline.Cx.t()) :: {:ok, Vf.Pipeline.Cx.t()} | {:error, error()}
  @callback act(cx :: Vf.Pipeline.Cx.t()) :: {:ok, act_outcome(), Vf.Pipeline.Cx.t()} | {:error, error()}
end
```

### 9.2 Context struct

```elixir
defmodule Vf.Pipeline.Cx do
  @type t :: %__MODULE__{
          event_id: String.t(),
          repo: term() | nil,        # the repository handle; opaque here (D-cx)
          policy: term(),            # the resolved policy; opaque here (D-cx)
          actor: map(),
          env: map(),
          emitted: [map()]
        }
  defstruct [:event_id, :repo, :policy, :actor, :env, emitted: []]
  # event_id: a UUIDv7, minted once before act and never changed
end
```

`emit/3` adds one event of a kind to `emitted`, and `emit_flow/3` adds flow events. Both are plain functions.

### 9.3 Run order and obligations

Order: resolve the repository by `needs`, then `preflight`, then `act`, then record one batch frame, then kick the flush.

- P-I1: the event id is minted once, before `act`, and never changes.
- P-I2: an action emits its events through `cx`.
- P-I3: a state-changing action records exactly one `command` event, and it is the last event in its batch frame. Its id matches the id in the reflog message.
- P-I4: a read-only action records no `command` event. Every command records one `trace` event.
- P-I5: a `:no_repo` action with `mutation` nil records nothing.
- P-I6: a record failure after `act` exits 75, and the message names the lost record.
- P-I7: an interrupt before `act` records nothing and exits 130. During `act` it records `interrupted` and exits 130. A second interrupt exits 130 at once.
- P-I8: a policy write records no trace.

### 9.4 Implementations

Each state-changing command has one module that implements this behaviour. Read-only commands implement it with `mutation` nil.

### 9.5 Conformance cases

- IF-P1: `name/0` is unique across commands.
- IF-P2: `mutation/0` is `nil` exactly when the action is read-only.
- IF-P3: `preflight` returns `{:ok, cx}` or `{:error, _}` and never records.
- IF-P4: `act` returns one of the `act_outcome` values.
- IF-P5: the events an action emits obey P-I3, P-I4 and P-I5.
- IF-P6: each rule in §9.6 refuses its case with exit 2 and records nothing.

Argument sanitising (redacting values of `-m`, `--message`, `-F`, `--file`, `--author`, `-c` and `--config-env`, stripping URL userinfo, and applying `send_file_paths = none`) is a plain function of the pipeline app. It is not part of this interface.

### 9.6 Git-flow rules checked in preflight

Preflight of every state-changing action checks these rules against the flow values (§2.1). Read-only actions are not checked. A violation returns `{:error, {:blocked, message}}`, where the message begins with the rule id. The command exits 2 and records nothing (IF-P3, IF-P6).

| Rule id                | Refused when                                                                                          |
| ---------------------- | ----------------------------------------------------------------------------------------------------- |
| `flow-direct-commit`   | a commit would target `master`, `dev`, a `release/<version>` or a `support/<version>` branch directly |
| `flow-direct-move`     | a long-running branch would move other than through the integrate action (§9.7)                       |
| `flow-merge-commit`    | the action would create a merge commit                                                                |
| `flow-branch-name`     | a branch name fails `branches.name_pattern` or its type's `format` (D30)                              |
| `flow-topic-placement` | a topic branch is created from a branch other than its `branched_from`, or outside its own worktree   |

### 9.7 Integration sequence

The integrate action, owned by the branch app, is the only action that moves a long-running branch. It runs these steps in order, inside one pipeline run:

1. Preflight: the rules of §9.6 apply. The topic branch must be a topic type with an `integrate_into` target.
2. Gate: the quality gate must have passed on the exact commit being integrated. Otherwise the action refuses with exit 2.
3. Review request: if none exists for the topic, `create_pr` opens one from the topic into `integrate_into`.
4. Approval: `pr_state` must be `:approved`. Otherwise the action refuses with exit 2 and names the request.
5. Integration: vf rebases or fast-forwards the topic onto `integrate_into`, using the strategy of the topic type, and pushes the target. The forge never merges.
6. Cleanup: vf deletes the remote and local topic branch and its worktree.
7. Record: vf writes the changelog entry and records the bump type, which is the `default_version_bump` of the topic type.

If step 5, 6 or 7 fails, the action reports the failure and exits 1. Steps that completed before it stay done.

## 10. Transporter

### 10.1 Behaviour and callbacks

```elixir
defmodule Vf.Transport do
  @type transport_error ::
          {:unavailable, retry_after_ms :: non_neg_integer() | nil}
          | {:failed, String.t()}
          | :timeout

  # Takes at most 25 items. Returns one ack per item it handled.
  @callback name(transporter :: term()) :: String.t()
  @callback send(transporter :: term(), items :: [map()]) ::
              {:ok, [Vf.Transport.Ack.t()]} | {:error, transport_error()}
end

defmodule Vf.Transport.Ack do
  @type t :: %__MODULE__{
          id: String.t(),
          status: :accepted | :duplicate | :retry | :rejected,
          reason: String.t() | nil
        }
  defstruct [:id, :status, :reason]
end
```

`items` are heartbeat items of the transporter protocol: a map with the event id, a sequence number, the machine id, the actor, and the heartbeat body.

### 10.2 The protocol (the contract with the external transporter)

The transporter is an external program that vf runs once per batch:

| Channel        | Format                                                                                                                                        |
| -------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| stdin          | NDJSON, one line per item: `{"id": "<event id>", "seq": <n>, "machine": "...", "actor": {...}, "heartbeat": {...}}`                           |
| stdout         | NDJSON acks, one line per handled item: `{"id": "<event id>", "status": "accepted" \| "duplicate" \| "retry" \| "rejected", "reason": "..."}` |
| stderr         | free text, kept in the delivery log, never parsed                                                                                             |
| exit 0         | every item has an ack line. A missing ack counts as `retry`.                                                                                  |
| exit 75        | transporter unavailable. Every item is `retry`. A `Retry-After` value may appear as a hint on stderr.                                         |
| any other exit | the whole batch is `retry`. The reason is the stderr tail.                                                                                    |
| timeout        | the child is killed, and the batch is `retry`                                                                                                 |

Ack meanings for vf:

- `accepted` and `duplicate`: the row is delivered.
- `retry`: the row stays pending, with backoff (§8.4).
- `rejected`: the row is dead-lettered. It is kept, never sent again, and counted by the doctor check.

The transporter dedupes on `id`. A repeated id is answered `duplicate`.

### 10.3 Invariants

- T-I1: an item is done only after an `accepted` or `duplicate` ack for its id.
- T-I2: a missing ack is `retry`, never done.
- T-I3: a batch has at most 25 items.
- T-I4: the command is never run through a shell.
- T-I5: tokens and `*_TOKEN` variables never reach the child's environment.

### 10.4 Implementations

- **Exec**: the child-process adapter. It is the planned live path. In this build it is a stub that exits 2 with "not available in this build" (R2). Its design, for when it is built:
  - the command is an argv list, and the batch goes on stdin;
  - the child's environment is cleared, then set to exactly `PATH` (copied from the parent), `VF_MACHINE`, `VF_VERSION` and `VF_TRANSPORT_BATCH` (the item count);
  - the command is resolved to an absolute path on `PATH` when the adapter is created. If it is not found, the result is `{:error, {:failed, "command not found: <name>"}}`, and nothing is started;
  - the timeout defaults to 30 seconds (30 000 ms), and the child is killed when it expires;
  - `machine` is a salted hash of the hostname, never the hostname.
- **Fake**: test support only. It returns scripted acks.

Plugin traffic never reaches vf. Editor plugins talk to the transporter.

### 10.5 Conformance cases

| ID   | Kind                 | Case                                                  | Assertion                                                        |
| ---- | -------------------- | ----------------------------------------------------- | ---------------------------------------------------------------- |
| T-1  | ExUnit, real process | a fake command that echoes accepted acks              | all items done                                                   |
| T-2  | ExUnit, real process | a fake command that omits one ack                     | that item is `retry` (T-I2)                                      |
| T-3  | ExUnit, real process | a fake command that exits 75                          | all items `retry`; no ack is parsed                              |
| T-4  | ExUnit, real process | a fake command that exits 1 with stderr               | batch `retry`; stderr tail kept                                  |
| T-5  | ExUnit, real process | a fake command that sleeps past the timeout           | killed; batch `retry`                                            |
| T-6  | ExUnit, real process | an ack `rejected`                                     | row dead-lettered, not retried                                   |
| T-7  | ExUnit, real process | an ack `duplicate`                                    | treated as done                                                  |
| T-8  | ExUnit               | a batch of 26 items                                   | rejected before anything starts (T-I3)                           |
| T-9  | ExUnit               | a command given as one string with `;`                | not run through a shell; argv kept as given (T-I4)               |
| T-10 | ExUnit, real process | `GITHUB_TOKEN` and `VF_FORGE_TOKEN` set in the parent | absent from the child's environment (T-I5)                       |
| T-11 | ExUnit               | an ack for an unknown id                              | ignored; no crash                                                |
| T-12 | property             | any ack sequence                                      | done only for `accepted` and `duplicate` (T-I1)                  |
| T-13 | ExUnit               | command name not on `PATH`                            | creation fails with "command not found"; nothing started         |
| T-14 | ExUnit, real process | the child's environment                               | exactly `PATH`, `VF_MACHINE`, `VF_VERSION`, `VF_TRANSPORT_BATCH` |

## 11. Refused or not supported

- `wrapper` is a forge access mode for git-level calls only. Every other call needs an explicit override (D-wrapper, §5.5).
- The forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build. Each exits 2 with not-available.
- `forge.sshAlias` is not supported.
- The spelling `codes` for a commit agent is not accepted. The value is `codex` (D-codex).
- The live transporter is not part of this design. It is refused with exit 2 until it is built (R2). The planned git callbacks of §4.1 are built in vf_git (C15).

## 12. Decisions

Decisions made in this document. Each is dated 2026-12-02.

| ID                 | Decision                                                                                                                                                                                                                                                                                                                                                                                    | Reason                                                                                                     |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| D-codeberg         | `codeberg` is not an accepted `forge.flavour` value. The host `codeberg.org` is still detected as `:forgejo`.                                                                                                                                                                                                                                                                               | Decided 2026-12-02.                                                                                        |
| D-codex            | the commit agent is `codex`. The spelling `codes` is not accepted.                                                                                                                                                                                                                                                                                                                          | The name `codex` is the one the commit app validates.                                                      |
| D-wrapper          | `wrapper` is a forge access mode for the git-level calls only. Every other call needs an explicit override (§5.5).                                                                                                                                                                                                                                                                          | Decided 2026-12-02. The wrapper is the vendored git library.                                               |
| D-release-key      | `release.type` is a policy key, with values `npm`, `hex` and `forge`, and default unset.                                                                                                                                                                                                                                                                                                    | The release target needs a policy value.                                                                   |
| D-tool             | the forge tool is fixed per flavour, with no policy key.                                                                                                                                                                                                                                                                                                                                    | Each flavour has one CLI tool.                                                                             |
| D-release-ref      | `release_ref` is `%{id, tag}`. It is obtained through `release_by_tag/2`.                                                                                                                                                                                                                                                                                                                   | Decided 2026-12-02.                                                                                        |
| D-ref              | `ref_tx` is an opaque term owned by the implementation.                                                                                                                                                                                                                                                                                                                                     | Callers use only the callbacks, never the transaction's fields.                                            |
| D-ref-stdin        | The transaction is written to `git update-ref --stdin` through `sh`, with the text in an environment variable, because `Vf.Exec` refuses stdin. This is the spawn method named in vf_git.md (C15).                                                                                                                                                                                          | The text is data in the environment, never interpolated into the script.                                   |
| D-ref-message      | One reflog message per commit, not per update, because `update-ref` takes one `-m` per transaction.                                                                                                                                                                                                                                                                                         | `ref_commit/2` takes the message.                                                                          |
| D-notes-missing    | `notes_read/3` reads a commit with no note as `nil`. Git also exits 1 for a commit it cannot find, so the commit is checked first and an unknown commit is an error.                                                                                                                                                                                                                        | Callers can tell a missing note from a missing commit.                                                     |
| D-git-error        | the planned git callbacks return `Vf.Git.Error.t()`: `{:spawn, message}` (git could not start, or a file it needs could not be written), `{:failed, code, output}` (git exited non-zero), `:interrupted` (the timeout stopped git) and `{:parse, output}`. The `cli` stub refuses with `{:not_available, message}` (R2), which is not a git failure. The built callbacks keep their shapes. | Decided 2026-12-03. C15 gives these shapes.                                                                |
| D-git-config-scope | `config_get/2` reads the effective config: the local value, then the global one, as git reads it. `config_set/3` and `config_list/2` use the local config. The readers that need the local layer, such as the `vf.*` layer, use `config_list/2`.                                                                                                                                            | Settled by the owner, 2026-12-04. It replaces the decision of 2026-12-03, which made `config_get/2` local. |
| D-git-numstat      | `numstat/2` runs `git diff --numstat --no-renames -z`. A rename is a delete and an add, and paths are not quoted.                                                                                                                                                                                                                                                                           | Decided 2026-12-03. The vendored diff has no `-z` and cannot turn rename detection off.                    |
| D-git-run          | `run/2` returns the exit status with the two streams apart. A non-zero status is `{:ok, output}`, and the caller decides what the status means.                                                                                                                                                                                                                                             | Decided 2026-12-03. The escape hatch reports what git did.                                                 |
| D-git-timeout      | a git call that reaches its 30-second timeout is `:interrupted`.                                                                                                                                                                                                                                                                                                                            | Decided 2026-12-03. It is the nearest shape C15 gives to a stopped call.                                   |
| D-impl-home        | `Vf.Git.impl/1` lives in vf_git, not in this app, because this app depends on no app.                                                                                                                                                                                                                                                                                                       | Decided 2026-12-03 (§4.2).                                                                                 |
| D-envelope         | the batch elements of the sink are maps.                                                                                                                                                                                                                                                                                                                                                    | The event schema is owned by its app, and this interface needs only a map.                                 |
| D-mutation         | `mutation` is an atom, `rule` is a string, `step` is an atom, and `error` is `{tag, message}`.                                                                                                                                                                                                                                                                                              | These types are used in callbacks, and their shapes are needed to implement them.                          |
| D-cx               | the context's `repo` and `policy` are opaque terms.                                                                                                                                                                                                                                                                                                                                         | The repository and policy types are owned by their apps.                                                   |
| D-release-by-tag   | the Forge behaviour gains `release_by_tag/2`, which finds the release a recipe created for a tag.                                                                                                                                                                                                                                                                                           | Decided 2026-12-02.                                                                                        |
| D-forge-target     | for `release.type` forge, the publish recipe runs first and makes the `dist/` files. vf then creates the release of the tag when none exists, with the notes `vf release <tag>`, and uploads the `dist/` files from the checkout, before it is removed.                                                                                                                                     | Decided 2026-12-02. Changed 2026-12-04 by the owner: vf creates a missing release.                         |
| D-owner            | `vf_release` runs the release phases and the forge upload.                                                                                                                                                                                                                                                                                                                                  | Decided 2026-12-02.                                                                                        |
| D-stubs            | the forge adapters, the commit-agent adapters and the transporter's live adapter are stubs in this build.                                                                                                                                                                                                                                                                                   | Decided 2026-12-02.                                                                                        |
| D-sinks            | the sink kinds are `otlp` and `transporter`. There is no generic file kind.                                                                                                                                                                                                                                                                                                                 | Decided 2026-12-02.                                                                                        |
| D-types            | the type decisions D-ref, D-envelope, D-mutation and D-cx stand as stated.                                                                                                                                                                                                                                                                                                                  | Confirmed 2026-12-02.                                                                                      |
| D-tool-confirm     | the forge tool is fixed per flavour, with no policy key.                                                                                                                                                                                                                                                                                                                                    | Confirmed 2026-12-02.                                                                                      |
| D-publish-name     | the publish recipe is named `publish`, so the default of `just.publish_recipe` is `publish`.                                                                                                                                                                                                                                                                                                | Stated by the owner 2026-12-02.                                                                            |
| D-upload-failure   | a failed upload fails the publish step loudly with `publish-failed`. A failure is never only a warning.                                                                                                                                                                                                                                                                                     | Stated by the owner 2026-12-02: a failing recipe fails loudly.                                             |
| D-flow-data        | the branch flow is data for the branch app. No behaviour or callback is defined for it.                                                                                                                                                                                                                                                                                                     | Decided 2026-12-02 (R6).                                                                                   |
| D-flow-owner       | the policy owns the flow keys, and the branch app owns what they do.                                                                                                                                                                                                                                                                                                                        | Confirmed 2026-12-02.                                                                                      |
| D-enforce          | the git-flow rules are checked in pipeline preflight of every state-changing action (§9.6).                                                                                                                                                                                                                                                                                                 | Stated by the owner 2026-12-02.                                                                            |
| D-pr               | the Forge behaviour gains `create_pr` and `pr_state`. It never merges.                                                                                                                                                                                                                                                                                                                      | Decided 2026-12-02.                                                                                        |
| D-pr-ref           | `pr_ref` is `%{id, source, target}`. Callers use it only through the Forge callbacks.                                                                                                                                                                                                                                                                                                       | Decided 2026-12-02. The fields are what the integrate action needs.                                        |
| D-pr-approval      | integration refuses unless the review request is `:approved`.                                                                                                                                                                                                                                                                                                                               | Stated by the owner 2026-12-02.                                                                            |
| D-integrate-local  | vf rebases or fast-forwards the topic onto the target and pushes it. The forge does not merge.                                                                                                                                                                                                                                                                                              | Stated by the owner 2026-12-02.                                                                            |
| D-gate-commit      | the quality gate must have passed on the exact commit being integrated.                                                                                                                                                                                                                                                                                                                     | Stated by the owner 2026-12-02.                                                                            |
| D-integrate-after  | integrate deletes the branch and its worktree, writes the changelog and records the bump type, in one action.                                                                                                                                                                                                                                                                               | Stated by the owner 2026-12-02.                                                                            |
| D-flow-defaults    | a new topic type takes the topic defaults; a new base branch takes the base defaults; topic types integrate into `dev`.                                                                                                                                                                                                                                                                     | Decided 2026-12-02.                                                                                        |
| D-flow-refs        | `branched_from` and `integrate_into` take only `master`, `dev`, `release/<version>` or `support/<version>`.                                                                                                                                                                                                                                                                                 | Decided 2026-12-02.                                                                                        |
| D-strategies       | `upstream_strategy` and `downstream_strategy` take `ff` or `rebase` only. Neither produces a merge commit.                                                                                                                                                                                                                                                                                  | Decided 2026-12-02.                                                                                        |
| D-tag-bool         | `tag` is a boolean: true for master, dev, support and release, false for topic types.                                                                                                                                                                                                                                                                                                       | Decided 2026-12-02.                                                                                        |
| D-name-checks      | a branch name must pass both the global name pattern and its type's format, checked in preflight.                                                                                                                                                                                                                                                                                           | Decided 2026-12-02.                                                                                        |

## 13. Points not yet decided

- The source of `VF_RELEASE_TYPE` (§6.2). The release phases pass it to the recipes, but this design does not yet say where it comes from. The natural source is the `default_version_bump` of the branch being released, but that is not decided.

## 14. Tests of this app

- IF-1: each behaviour exports exactly the callbacks listed in this document.
- IF-2: `protected_branches/1` is the only optional callback, and it is the forge's.
- IF-3: each struct has exactly the fields listed in this document.
- IF-4: the app has no runtime dependency, and no call from it reaches another app.
- IF-5: every type named in a callback is defined in this app, or is one of the opaque terms of §12.
- IF-6: every forge, commit-agent and transporter stub returns `{:error, {:not_available, _}}` for each callback, and the process exits 2 (R2).
- IF-7: no module in this app defines or implements the branch flow (§2.1). The branch flow has no callback.

Each implementation passes the conformance cases of its behaviour: §5.10 (forge), §7.7 (commit agent), §8.5 (sink), §9.5 (pipeline action), §10.5 (transporter), and §4.2 (git backend).

## 15. Forge interface: changes adopted (2026-12-02)

These changes supersede the sections above where they differ. They are not edited into the text above them. Section 1 and §5.4 stay as written.

### 15.1 Scope

- Section 1 excluded the plain functions `detect/2`, `parse_remote/1` and `flavour_from_name/1` from this app. That exclusion is withdrawn for these three functions. They are module functions of `Vf.Forge`, the same module as the behaviour, which is where C16 freezes them.
- They are pure. They read no file, start no process, and call no other app (R5, IF-4). Every app that reads a remote gets the same answer from them (F-I1).
- Not in this app: the adapter registry, `open/4`, each adapter's `flavour/0` and `open/4`, and the adapters themselves. These stay in `vf_repo`, as §5.3 and §2 already say.

### 15.2 Signatures

```elixir
@type hint :: :gitea | :forgejo | :github | :gitlab | nil

@spec flavour_from_name(String.t()) :: {:ok, :gitea | :forgejo | :github | :gitlab} | {:error, forge_error()}
@spec parse_remote(String.t()) :: {:ok, Vf.Forge.ForgeRepo.t()} | {:error, forge_error()}
@spec detect(remote_url :: String.t(), hint :: hint()) :: {:ok, flavour()} | {:error, forge_error()}
```

`detect/2` takes a flavour atom or `nil`, not the policy string. The caller converts `forge.flavour` with `flavour_from_name/1` (D-forge-hint). A hint of any other value is a programming error and raises `FunctionClauseError`.

### 15.3 Rules

**Remote forms** (D-forge-forms). `parse_remote/1` accepts four forms:

- scp-like: `git@host:owner/name.git`
- `https://[user@]host[:port]/owner/name[.git][/]`
- `http://` in the same shape
- `ssh://[user@]host[:port]/owner/name[.git][/]`

Any other form is a usage error.

**Owner and name** (D-forge-owner). The name is the last path segment, with a `.git` suffix removed. The owner is every segment before it, joined with `/`, so GitLab subgroups work. A trailing `/` is ignored. A path needs at least two non-empty segments, and a name that is empty after the `.git` is removed is a usage error.

**Port** (D-forge-port). An explicit port is parsed as an integer and must be from 1 to 65535. An http(s) port becomes `ForgeRepo.port`, and it is stored even when it is the default, such as 443. An ssh port is parsed and checked the same way, then dropped, so `port` is `nil` for ssh (F-I6). An absent port is `nil`.

**Host** (D-forge-host). `ForgeRepo.host` is lowercase. Detection compares lowercase hosts and ignores the port, so `https://GitHub.com:8443/o/n` is `:github`.

**Errors** (D-forge-error). A rejected remote returns `{:usage, "not a remote URL this build understands"}`. The message never repeats the URL, because a URL can carry a token in its userinfo (F-I3, R4). The same message is used for every rejection, including a bad port, an unknown scheme, a single-segment path and whitespace anywhere in the URL.

**Detection order** (D-forge-hint-order). `detect/2` first calls `parse_remote/1`, and a parse error wins even when a hint is set. Then, when the hint is set, it returns the hint. When it is `nil`, it checks the host: `github.com` is `:github`, `gitlab.com` is `:gitlab`, `codeberg.org` is `:forgejo`. Any other host is `{:unknown, host}`, returned as `{:ok, _}`, not as an error (FG-4).

**Flavour names** (D-forge-flavour-names). `flavour_from_name/1` accepts exactly `forgejo`, `github`, `gitlab` and `gitea`, in lowercase. Anything else, including `codeberg` (D-codeberg), is `{:usage, _}`.

### 15.4 Invariants

- F-I1: all three functions are total. They return `{:ok, _}` or `{:error, {:usage, _}}`, and they never raise for a binary input.
- F-I3: no error message contains any part of the input URL.
- F-I6: `ForgeRepo.port` comes from the URL only, and the ssh port is never stored.

### 15.5 Tests in this app

| Case          | Where        | Scope                                                                              |
| ------------- | ------------ | ---------------------------------------------------------------------------------- |
| FG-1          | vf_interface | `parse_remote/1` for the four forms, owner, name, host and port                    |
| FG-2          | vf_interface | `detect/2` for github.com, gitlab.com and codeberg.org                             |
| FG-3          | vf_interface | the hint overrides the known host                                                  |
| FG-4          | vf_interface | an unknown host gives `{:unknown, host}` (its capabilities are checked in vf_repo) |
| F-I1          | vf_interface | totality over a list of awkward inputs                                             |
| F-I3          | vf_interface | a token in the URL never appears in an error                                       |
| F-I6          | vf_interface | the port comes from the URL, and an ssh port is dropped                            |
| FG-5 to FG-10 | vf_repo      | the adapters, the registry and the conformance cases                               |
| AD-1 to AD-11 | vf_repo      | the adapter conformance cases (§5.10)                                              |

### 15.6 Decisions

| ID                    | Decision                                                                                                                                      |
| --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| D-forge-pure          | `detect/2`, `parse_remote/1` and `flavour_from_name/1` are module functions of `Vf.Forge` in this app. The registry and the adapters are not. |
| D-forge-forms         | The four remote forms in §15.3.                                                                                                               |
| D-forge-owner         | The owner is every path segment before the last.                                                                                              |
| D-forge-port          | An explicit port is 1 to 65535. An ssh port is range-checked too, because it is parsed, then dropped.                                         |
| D-forge-host          | The host is lowercased, and detection ignores the port.                                                                                       |
| D-forge-error         | Every rejection is `{:usage, message}`, and the message never contains the URL.                                                               |
| D-forge-hint          | The hint is a flavour atom or `nil`. The caller converts the policy string.                                                                   |
| D-forge-hint-order    | A parse error wins over the hint, and the hint wins over the known host.                                                                      |
| D-forge-flavour-names | Exact lowercase names only.                                                                                                                   |

### 15.7 Assumptions

These were stated and confirmed on 2026-12-02:

- A trailing `/` is ignored, and a `.git` suffix is removed from the name.
- Leading or trailing whitespace in a remote is a usage error, and so is whitespace anywhere in it.
- An unknown host returns `{:ok, {:unknown, host}}`.
- A hint that is not a flavour atom or `nil` raises `FunctionClauseError`. It is not a returned error.

## 16. Commit-message agent: changes adopted (2026-12-02)

These changes supersede the sections above where they differ. Section 7.4 and §1 stay as written.

### 16.1 Scope

- Section 1 excluded `validate/2-3` from this app. That exclusion is withdrawn. `validate/2` and `validate/3` are module functions of `Vf.Commit.Agent`, the same module as the behaviour. They are pure, and they are not callbacks.
- Every agent's output goes through them (§7.4), so one definition serves every adapter, and no adapter is called (A-I4).
- `known_agents/0` stays out. Policy owns the list (§11.1; vf_config's D14).

### 16.2 Signatures

```elixir
@type validate_opts :: [style: message_style(), allow_coauthor: boolean()]

@spec validate(message :: String.t(), subject_max :: pos_integer()) ::
        {:ok, String.t()} | {:error, agent_error()}
@spec validate(message :: String.t(), subject_max :: pos_integer(), validate_opts()) ::
        {:ok, String.t()} | {:error, agent_error()}
```

`validate/2` is `validate/3` with `style: :plain` and `allow_coauthor: false`. A style other than `:plain` or `:conventional` is a programming error and raises `FunctionClauseError`, as an invalid hint does in §15.

### 16.3 Rules

The checks run in the order of §7.4:

1. **Strip** (D-agent-strip). Lines are split on a line feed, and line endings are kept. A carriage return that ends the last kept line goes with the blank lines. Leading and trailing blank lines are removed. Then a fence is removed only when it wraps the whole message: the first non-blank line starts with three backticks, and the last non-blank line is three backticks alone (D-agent-fence). A fence inside the body is kept. Blank lines are removed again after the fence.
2. **Empty** (AG-3). If nothing is left, the result is `{:error, :empty}`.
3. **Subject length** (AG-4). The subject is the first line. Its length is counted in graphemes (`String.length/1`). Longer than `subject_max`, the result is `{:error, {:too_long, subject_max}}`, and the message is never truncated (A-I2, D-agent-length).
4. **Co-author trailer** (AG-5). The check is case-sensitive, and it looks for `Co-Authored-By:` anywhere in the message. With `allow_coauthor: false`, the result is `{:error, {:malformed, "message contains a Co-Authored-By: trailer"}}` (D-agent-coauthor). With `allow_coauthor: true`, the check passes.
5. **Conventional subject** (AG-6). With `style: :conventional`, the subject must match `^[a-z]+(\([^)]+\))?!?: .+`. Otherwise the result is `{:error, {:malformed, subject}}`. With `style: :plain`, this check passes.

On success the result is `{:ok, text}`, where `text` is the stripped message. Nothing else in it changes (A-I2).

### 16.4 Invariants

- A-I2 holds: `validate` changes nothing except fences and blank lines.
- `validate` is total: for any binary and any positive `subject_max`, it returns `{:ok, _}` or `{:error, _}` and never raises.

### 16.5 Tests in this app

| Case             | Scope                                                                     |
| ---------------- | ------------------------------------------------------------------------- |
| AG-1             | the behaviour module reaches no adapter (IF-4)                            |
| AG-2             | stripping of fences and blank lines                                       |
| AG-3             | empty and whitespace-only input                                           |
| AG-4             | a subject of 73 characters is refused, not truncated                      |
| AG-5             | `Co-Authored-By:` is refused with the flag off and accepted with it on    |
| AG-6             | a conventional subject is required when the style asks for one            |
| CN-2             | the behaviour module is at most 400 lines (§7.8)                          |
| AG-7, AG-8, AG-9 | `build/1` and the prompt, which belong to the adapters and the commit app |

### 16.6 Decisions

| ID               | Decision                                                                                                         |
| ---------------- | ---------------------------------------------------------------------------------------------------------------- |
| D-agent-strip    | Blank lines are removed at both ends, and a fence is removed only when it wraps the whole message.               |
| D-agent-fence    | The opening fence is three backticks, optionally followed by a word. The closing fence is three backticks alone. |
| D-agent-length   | The subject is counted in graphemes.                                                                             |
| D-agent-coauthor | The check is case-sensitive, and it covers the whole message.                                                    |
| D-agent-order    | The checks run in the order of §7.4, and the first failure is the result.                                        |

## 17. IF-6 typing: changes adopted (2026-12-02)

These changes supersede the sections above where they differ.

- The stubs of the commit agents and the transporter must refuse every call with `{:error, {:not_available, _}}` (IF-6, R2). Section 7.1 and §10.1 did not allow this.
- `agent_error` gains `{:not_available, message}`, and `build/1` may return `{:error, agent_error()}` as well as a `CommandSpec`.
- `transport_error` gains `{:not_available, message}`.
- Each stub owns its refusal. The commit-agent stubs live in `vf_commit`, from C18. The transporter's live adapter lives in `vf_waka`, from C21.
- Callbacks with no error case return values that are true for any build: `name/0`, `binary/0` and `needs_pty/0`. The same rule applies to the forge stubs in vf_repo.
- The rule matches the forge error type, which already has `:not_available` (vf_repo §8.2, decision D-stub-repo).
