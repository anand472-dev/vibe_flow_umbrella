# vf_git: design

Status: built in part, as the spec states. It was amended by the owner on 2026-12-01 and extended on 2026-12-03. This build implements the read callbacks in the Public API below, and the planned callbacks that are not answered by a built callback. The rest of the planned surface is not in this build. Where the spec disagrees with itself, and its Status and Acceptance do not settle it, Gaps lists it. The C15 spec is the source of the Design section.

## C15 spec: vf_git

### Purpose

App: vf_git. Kind: behaviour (`Vf.Git.Backend`).

The git behaviour surface. The behaviour module does no process spawn and no filesystem I/O. Every app that needs git depends on this app, not on an implementation: the wrapper backend (`Vf.Git.Wrapper`, the MVP, ADR-E17) or the CLI backend (`Vf.Git.CLI`, a stub that refuses every call in this build). The git2 backend is dropped. The parity tests for the backend switch (flip `git.backend`, same input, same result) cannot run in this build, because the `cli` backend refuses every call; they run once it works.

### Depends on and used by

Depends on: the standard library, and the vendored `git_wrapper_ex` (ADR-E17). Git is spawned only through `Vf.Exec` (see Vf.Exec below).

Used by: vf_config (the base-tip rule and the local `vf.*` layer), vf_cli (`vf doctor`). The other users of this app are not built yet.

### Public API (built)

```elixir
defmodule Vf.Git.Backend do
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @callback status(path :: Path.t()) :: {:ok, term()} | {:error, term()}
  @callback root(path :: Path.t()) :: {:ok, String.t()} | {:error, term()}
  @callback head(path :: Path.t()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(path :: Path.t(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(path :: Path.t(), pattern :: String.t()) :: {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(path :: Path.t(), ref :: String.t(), file :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback ref_tx(path :: Path.t()) :: {:ok, Vf.Git.RefTx.t()} | {:error, term()}   # an empty transaction; see Design
  @callback notes_read(path :: Path.t(), notes_ref :: String.t(), commit :: String.t()) :: {:ok, String.t() | nil} | {:error, term()}   # the note on a commit, nil when none
  @callback notes_list(path :: Path.t(), notes_ref :: String.t()) :: {:ok, [{String.t(), String.t()}]} | {:error, term()}   # {commit, blob} pairs
  @callback patch_id(path :: Path.t(), commit :: String.t()) :: {:ok, String.t() | nil} | {:error, term()}   # git diff-tree -p --root -M | git patch-id --stable; nil for an empty commit
  @callback notes_add(path :: Path.t(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) :: :ok | {:error, term()}   # replaces the note on commit; one commit on notes_ref (not atomic with other refs)
  @spec impl(:wrapper | :cli) :: module()   # the backend module for a git.backend name
end
```

- `path` is the repository's working directory, and the backend handle is that path.
- `head/1` reports the checked-out branch, or the branch of a stopped rebase (read from its `head-name`). `branch` is nil when HEAD is detached with no rebase. `linked?` is true when the git dir differs from the common dir (a linked worktree). `rebasing?` is true while a rebase is stopped. It works on a repository with no commits.
- `root/1` is the top-level directory of the repository containing `path`. Outside a repository it is an error.

The ref transaction signatures, for the module described under Design (its status is in Gaps):

```elixir
# update(t(), reference, new :: oid(), old :: :absent | {:is, oid()}, msg) :: {:ok, t()} | {:error, ...}
# delete(t(), reference, oid(), msg) :: {:ok, t()} | {:error, ...}     # removes reference if it is still at oid
# commit(t()) :: :ok | {:error, {:moved, reference :: String.t()} | :locked | {:git, Vf.Git.Error.t()}}   # atomic; {:moved, ref} on CAS failure
```

### Planned surface

The planned callbacks are listed in vf_interface §4.1 and are not repeated here. Each one is either answered by a built callback (Mapped, not built) or built in `Vf.Git.Wrapper` (Built for the planned surface).

#### Mapped, not built

These planned callbacks are answered by a built callback with the same meaning and another shape. The built callback is the only one, so no second callback answers the same question.

| Planned                               | Built                                                      | Difference                                                                                                                                                                          |
| ------------------------------------- | ---------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `root(repo)`                          | `root/1`                                                   | returns `{:ok, path}` and an error outside a repository                                                                                                                             |
| `head_branch(repo)`                   | `head/1`, field `branch`                                   | `head/1` also gives `linked?` and `rebasing?`; `branch` is nil when HEAD is detached                                                                                                |
| `rev_parse(repo, rev)`                | `ref_tip/2`                                                | the rev is peeled to a commit (`^{commit}`); a missing rev is an error, not `{:ok, nil}`                                                                                            |
| `ref_tx(repo)`, the ref transaction   | `ref_tx/1`, `ref_update/4`, `ref_delete/3`, `ref_commit/2` | the transaction is an opaque term of the wrapper. The `Vf.Git.RefTx` module is not built, and its errors are the built ones (`{:moved, ref}`, `:locked`, `{:failed, code, output}`) |
| `notes_read(repo, notes_ref, commit)` | `notes_read/3`                                             | the same                                                                                                                                                                            |

#### Built for the planned surface

These are built in `Vf.Git.Wrapper` and return `Vf.Git.Error.t()` errors. The structs `Vf.Git.RefInfo`, `Vf.Git.ReflogEntry`, `Vf.Git.CommitInfo` and `Vf.Git.NumstatRow` are defined in vf_interface §4.1. Their fields are the ones the callbacks need; the spec gives none.

- Vendored library: `config_get/2` (the effective config: the local value, then the global one, as git reads it; settled by the owner, 2026-12-04), `config_set/3` (local config), `refs/2`, `is_ancestor/3`, `worktrees/1`, `index_tree/1`, `commit_index/3` (`commit-tree` on the index tree), and `worktree_tree/2` (the real index copied to the scratch file, `git add -A` and `git write-tree` with `GIT_INDEX_FILE`).
- Raw git through `Vf.Git.Raw`, because the library lacks the option: `reflog/3` (its `--since`, with the library's arguments and parser), `log_range/3` (several revisions, with the library's parser), `numstat/2` (`--no-renames` and `-z`), and `run/2` (stdout and stderr returned apart).
- `Vf.Git.Errors` maps the error terms: a non-zero exit is `{:failed, code, output}`, a process that could not start is `{:spawn, message}`, a timeout is `:interrupted`, an unreadable output is `{:parse, output}`. So `Vf.Git.Error.t()` is `{:spawn, String.t()}`, `{:failed, code, output}`, `:interrupted` or `{:parse, String.t()}`.
- `run/2` returns `%{status: non_neg_integer(), stdout: binary(), stderr: binary()}`. This app does not use the process module directly.

### Design

- Callers pass the repository path and the backend module, so a test can pass a fake once one exists (not built).
- `Vf.Git.Wrapper` runs git through `Vf.Git.Runner`, which runs every process through `Vf.Exec` (ADR-E17).
- `Vf.Git.CLI` refuses every callback with `{:error, {:not_available, _}}` (exit 2 upstream).
- Errors are tagged tuples.
- The reflog reason is `vf: <command> <id>`.
- Git tree ids are git object ids, compared exactly. They are not the `sha256:` hashes that vf emits, so GT-13 checks exact equality.
- The ref transaction (`Vf.Git.RefTx`; the spec's Design marks it built, see Gaps): `update/5` stages a ref change and writes nothing, and returns the new transaction. `commit/1` takes the transaction by value and hands it to its applier, so nothing is applied until `commit/1`. The default applier, `Vf.Git.RefTx.UpdateRef`, runs one `git update-ref --create-reflog -m <message> --stdin`, which compare-and-swaps every ref, so a miss, a held lock or a git failure changes no ref. The test double `FakeGit` supplies an in-memory applier with the same rule. `:absent` means the ref must not exist. `delete/4` removes a ref that is still at the expected oid; git reads the zero id as the new value. Errors are `{:moved, ref}`, `:locked` and `{:git, {output, code}}`. Stdin reaches git through `Vf.Exec` (see its moduledoc).

### Vf.Exec (process seam)

Status: built. The spawn method below was approved by the owner on 2026-12-01. It replaces the `env -i` wrapper that an earlier decision named.

- Spawn method: each child is `sh`, started directly by a port (`Port.open` with `{:spawn_executable, ...}`). The `:env` pairs go to the port as its `:env` option. No pair is ever on argv, so a forge token (such as `TEA_TOKEN` or `GH_TOKEN`) is not visible to `ps`.
- Environment: the child gets `PATH` and `HOME` from the parent (when set), the `:env` pairs on top, and the stdin path. Every other inherited variable is set to `false` in the port's `:env`, which unsets it there, so the child environment is the same as the one the `env -i` wrapper gave.
- Stdin is unchanged: the `:input` file path travels as `VF_EXEC_STDIN`, and the script unsets it before it execs the binary.
- Why not keep `env -i`: its `NAME=value` arguments sit on `env`'s argv until `env` execs `sh`, so a token is visible in that window. Passing the pairs through the port's environment removes that window.
- Timeout: on `:timeout`, `Vf.Exec` sends SIGKILL to the child's process group (`kill -KILL -- -PGID`). The child leads its group, so the processes it started die too and none keeps the output pipe open. The port reports the exit only when the pipe closes, so the wait for that report is bounded (1 s); if the report still does not come, the port is closed. Approved by the owner on 2026-12-01. Not covered: a process that outlives a normal exit and keeps the pipe open holds the call until the timeout (or indefinitely under `:infinity`).
- Test: `Vf.Exec.spawn_spec/4` is pure and its argv holds no pair value. A real child sees the wanted pair and not an unrelated variable of the test process (`apps/vf_git/test/vf/exec_test.exs`).

### Invariants

- I1: Only `Vf.Git.Wrapper` spawns a git process, through `Vf.Exec`. Built, and checked by the tests that run real git and by the guard test (GT-11, see Acceptance).
- I2: The behaviour module has no process spawn and no filesystem I/O. `Vf.Git.Wrapper` does I/O through the runner, as the Design says.
- I3 to I5: planned surface only.

### Tests

Paths are relative to `apps/vf_git`.

#### Built tests

| ID  | Kind             | Case                                                                                | Assertion                                             | File                             |
| --- | ---------------- | ----------------------------------------------------------------------------------- | ----------------------------------------------------- | -------------------------------- |
| B-1 | ExUnit, real git | `head/1`: branch, detached HEAD, linked worktree, stopped rebase, unborn repository | `branch`, `linked?` and `rebasing?` as the state says | `test/vf/git/wrapper_test.exs`   |
| B-2 | ExUnit, real git | `ref_tip/2`: an existing and a missing ref                                          | the commit id, or `{:error, _}`                       | `test/vf/git/wrapper_test.exs`   |
| B-3 | ExUnit, real git | `root/1`, from a subdirectory and outside a repository                              | the top-level path, or an error                       | `test/vf/git/wrapper_test.exs`   |
| B-4 | ExUnit, real git | `config_list/2`, `show_file/3`, and their error cases                               | the entries, the file contents, or `:not_found`       | `test/vf/git/wrapper_test.exs`   |
| B-5 | ExUnit, real git | `status/1` in a clone of a bare remote                                              | ok, and the pushed commit reaches the remote          | `test/vf/git/wrapper_test.exs`   |
| B-6 | ExUnit           | `Vf.Git.CLI` refuses every callback                                                 | `{:error, {:not_available, _}}`                       | `test/vf/git/cli_test.exs`       |
| B-7 | ExUnit           | `impl/1` maps `:wrapper` and `:cli`                                                 | the module names                                      | `test/vf/git_test.exs`           |
| B-8 | ExUnit           | `GitDirs` arguments and output parsing                                              | the two dirs, or an error                             | inside `head/1` (see Acceptance) |

#### Conformance cases (GT, built)

Written as ExUnit in `apps/vf_git/test/conformance/`, against `Vf.Git.Wrapper`, with real git. Each case asserts one callback's result and covers its error case. GT-10 is not here: the acceptance line omits it, and the spec gives no reason (see Gaps).

| ID    | Callback          | Assertion                                                                         | Error case                                     | File                                               |
| ----- | ----------------- | --------------------------------------------------------------------------------- | ---------------------------------------------- | -------------------------------------------------- |
| GT-1  | `config_get/2`    | the effective value (local, then global); nil for an unset key                    | a key with no section; outside a repository    | `test/conformance/config_test.exs`                 |
| GT-2  | `config_set/3`    | writes the local value, and a second write replaces it                            | outside a repository                           | `test/conformance/config_test.exs`                 |
| GT-3  | `refs/2`          | the refs under the pattern, with their commits; no match is `[]`                  | outside a repository                           | `test/conformance/refs_test.exs`                   |
| GT-4  | `reflog/3`        | newest first, with the whole subject; `since` keeps the later entries             | a missing reference                            | `test/conformance/refs_test.exs`                   |
| GT-5  | `log_range/3`     | commits of every include, minus the exclude; an empty include is `[]`             | an unknown commit; a missing directory (spawn) | `test/conformance/history_test.exs`                |
| GT-6  | `numstat/2`       | added and deleted lines per path; binary is nil; a rename is a delete and an add  | an unknown range                               | `test/conformance/history_test.exs`                |
| GT-7  | `is_ancestor/3`   | true for an ancestor; false for a diverged commit and for a descendant            | an unknown commit                              | `test/conformance/history_test.exs`                |
| GT-8  | `worktrees/1`     | the main checkout and each linked worktree                                        | outside a repository                           | `test/conformance/history_test.exs`                |
| GT-9  | `commit_index/3`  | a commit on the parent with the index tree; no ref moves; nil parent makes a root | an unknown parent                              | `test/conformance/trees_test.exs`                  |
| GT-11 | guard             | no module in `lib/` starts a process except `Vf.Exec`                             | (app-wide)                                     | `test/vf/git/spawn_guard_test.exs` (built earlier) |
| GT-12 | `index_tree/1`    | the tree of the index, not of the working tree                                    | outside a repository                           | `test/conformance/trees_test.exs`                  |
| GT-13 | `worktree_tree/2` | every working-tree path; the real index is unchanged; no index yet starts empty   | a scratch path in a missing directory (spawn)  | `test/conformance/trees_test.exs`                  |
| GT-14 | `run/2`           | the status, and stdout and stderr apart; the handle's PATH chooses git            | a missing directory (spawn)                    | `test/conformance/run_test.exs`                    |

### Non-functional requirements

- NFR-C15-1: Compiles with `mix compile --warnings-as-errors`; no native code.
- NFR-C15-3: Source ≤ 1,500 lines.

### Acceptance (built subset)

- [x] B-1 to B-8 pass, and `vf_git` meets its coverage threshold, which is set per project (vf_config D18; ADR-E09) (`mix coveralls`, enforced by the quality gate).
- [x] Built 2026-12-03: B-6 (`Vf.Git.CLI` refuses every callback, `test/vf/git/cli_test.exs`), B-7 (`Vf.Git.impl/1`, `test/vf/git_test.exs`). B-1 to B-5 are covered by `test/vf/git/wrapper_test.exs`, under the names of its tests. B-8's parsing is inside `head/1`, because this build has no `GitDirs` module.
- [x] The guard test for I1 (GT-11, app-wide) is built as `test/vf/git/spawn_guard_test.exs`.
- [x] Built 2026-12-03: GT-1 to GT-9 and GT-12 to GT-14 (the GT table), in `apps/vf_git/test/conformance/`. GT-11 is the guard `test/vf/git/spawn_guard_test.exs`. GT-10 is not built: the acceptance line omits it, as the spec does (see Gaps).
- [ ] Callers can run their unit tests on a fake backend: not built.

### Out of scope (this build)

The planned callback names listed under Mapped, not built (each has a built answer above), the git2 backend (dropped), any git process outside `Vf.Git.Wrapper`, and policy reads. Also not built from the planned surface: the `Vf.Git.RefTx` module (see Gaps: the Design marks it built), the helpers `Vf.Git.Lifecycle`, `Vf.Git.reflog_message/2` and `Vf.Git.ErrorLine.strip_hints/1`, the shared conformance macro (`Vf.Git.Conformance`), and the `FakeGit` test double. `:interrupted` is returned only when the timeout stops git; an interrupt from the user is not handled.

### Gaps

Owned gap items, in plain words:

- the behaviour half of the git command layer
- the ref transaction
- repository discovery
- recording refs (the ref snapshot)

The spec's gap line says only the read callbacks are built, and the rest stays open. The built lists also name write callbacks; see the contradictions below.

Open items:

- The fake backend is not built, so callers cannot run their unit tests without git.
- GT-10 is not built. The acceptance line omits it, and the spec gives no reason. The owner of this spec decides.
- Where the shared conformance suite lives, for `Vf.Git.Wrapper` and for the `FakeGit` double, is not decided.

Where the spec disagrees with itself, and neither its Status nor its Acceptance settles it:

- `Vf.Git.RefTx`: the Design marks the module built. The Out of scope list and the Mapped table say it is not built.
- Ref transaction names: the Design uses `update/5`, `delete/4`, `commit/1` and the applier `Vf.Git.RefTx.UpdateRef`. The Mapped table and the built callbacks use `ref_update/4`, `ref_delete/3` and `ref_commit/2`.
- The git failure of the ref transaction is written three ways: `{:failed, code, output}` (Mapped table), `{:git, {output, code}}` (Design) and `{:git, Vf.Git.Error.t()}` (signatures).
- The `FakeGit` double: the Design says it supplies the in-memory applier. The Out of scope list says it is not built.
- Built callbacks: the Design says the write callbacks and the escape hatch belong to the planned surface, and the gap line says only read callbacks are built. The built lists include `config_set/3`, `notes_add/4`, `ref_tx/1`, `commit_index/3`, `worktree_tree/2` and `run/2`.
- Invariant I1 says the guard test is not built. The GT table and the Acceptance say it is built. This file follows the Acceptance.
