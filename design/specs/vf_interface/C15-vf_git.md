# C15 vf_git

Migrated from C15-vibe_git.md (Rust build). Elixir app(s): vf_git, behaviour `Vf.Git.Backend`.

App: `vf_git`. Group: C15. Kind: behaviour (`Vf.Git.Backend`). Status: built in part, amended (owner, 2026-12-01), and extended (2026-12-03). This build implements the read callbacks in the Public API below, and the planned callbacks under "Planned surface" that are not answered by a built callback. The rest of the Rust surface is not in this build.

## Purpose

The git behaviour surface. The behaviour module does no process spawn and no filesystem I/O. Every app that needs git depends on this app, not on an implementation: the wrapper backend (`Vf.Git.Wrapper`, the MVP, ADR-E17) or the CLI backend (`Vf.Git.CLI`, a stub that refuses every call in this build, ADR-E05). The git2 backend is dropped (ADR-E05).

## Gaps owned

F1-git-cmd (trait half), C4-reftx (trait `RefTxn`), F4-repo-discover (trait `GitRepo`), FL3-record-refs (`RefSnapshot`). Only the read callbacks are built; the rest stays open.

## Depends on (workspace)

Stdlib, and the vendored git_wrapper_ex (ADR-E17). Git is spawned only through `Vf.Exec` (NFR-E4). Used by: `vf_config` (the base-tip rule and the local `vf.*` layer), `vf_cli` (`vf doctor`). The other users in the Rust list are not built yet.

## Public API (built)

```elixir
defmodule Vf.Git.Backend do
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @callback status(path :: Path.t()) :: {:ok, term()} | {:error, term()}
  @callback root(path :: Path.t()) :: {:ok, String.t()} | {:error, term()}
  @callback head(path :: Path.t()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(path :: Path.t(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(path :: Path.t(), pattern :: String.t()) :: {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(path :: Path.t(), ref :: String.t(), file :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback ref_tx(path :: Path.t()) :: {:ok, Vf.Git.RefTx.t()} | {:error, term()}   # an empty transaction; C15 RefTx below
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

## Planned surface (partly built)

The Rust surface below is kept as the target. The callbacks under "Mapped, not built" are answered by built callbacks. The other planned callbacks are built in `Vf.Git.Wrapper` (see "Built for the planned surface"). The rest is not built.

```elixir
defmodule Vf.Git.Backend do
  @type repo :: term()                                  # the backend handle; Vf.Git.Wrapper keeps the repository root
  @type oid :: String.t()                               # hex object id
  @callback root(repo()) :: Path.t()
  @callback head_branch(repo()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}
  @callback rev_parse(repo(), rev :: String.t()) :: {:ok, oid() | nil} | {:error, Vf.Git.Error.t()}
  @callback config_get(repo(), key :: String.t()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}   # the effective value: the local config, then the global one (2026-12-04)
  @callback config_set(repo(), key :: String.t(), val :: String.t()) :: :ok | {:error, Vf.Git.Error.t()}
  @callback refs(repo(), pattern :: String.t()) :: {:ok, [Vf.Git.RefInfo.t()]} | {:error, Vf.Git.Error.t()}
  @callback reflog(repo(), reference :: String.t(), since :: String.t() | nil) :: {:ok, [Vf.Git.ReflogEntry.t()]} | {:error, Vf.Git.Error.t()}
  @callback log_range(repo(), include :: [oid()], exclude :: [oid()]) :: {:ok, [Vf.Git.CommitInfo.t()]} | {:error, Vf.Git.Error.t()}
  @callback numstat(repo(), range()) :: {:ok, [Vf.Git.NumstatRow.t()]} | {:error, Vf.Git.Error.t()}
  @callback is_ancestor(repo(), oid(), oid()) :: {:ok, boolean()} | {:error, Vf.Git.Error.t()}
  @callback worktrees(repo()) :: {:ok, [Path.t()]} | {:error, Vf.Git.Error.t()}
  @callback ref_tx(repo()) :: {:ok, Vf.Git.RefTx.t()} | {:error, Vf.Git.Error.t()}
  @callback notes_read(repo(), notes_ref :: String.t(), commit :: oid()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}
  @callback commit_index(repo(), parent :: oid() | nil, message :: String.t()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}   # tree from the index, one commit object; moves no ref (C02 implements, C15 fake implements)
  @callback index_tree(repo()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}          # tree of the real index, as `git write-tree` (vf_quality records it)
  @callback worktree_tree(repo(), scratch :: Path.t()) :: {:ok, oid()} | {:error, Vf.Git.Error.t()}   # tree of the working tree: the real index copied to `scratch`, all paths added, that tree written (vf_quality records it)
  @callback run(repo(), args :: [String.t()]) :: {:ok, output()} | {:error, Vf.Git.Error.t()}   # escape hatch for mutating subcommands not yet modelled (push, fetch, rebase, worktree, checkout); see ADR-0006
end
# output :: %{status: non_neg_integer(), stdout: binary(), stderr: binary()}   (own map: this app does not use the process module directly)
# Vf.Git.Error.t() :: {:spawn, String.t()} | {:failed, code :: integer(), stderr :: String.t()} | :interrupted | {:parse, String.t()}
# Pure helpers, moved here from C02 so that callers never depend on the CLI module. No I/O.
# Vf.Git.Lifecycle.keys_for(branch) :: BranchKeys; rename_keys/...; drop_keys/...; check_slug(slug, pattern :: Regex.t()) :: boolean()
# Vf.Git.reflog_message(command, event_id) :: String.t()        # "vf: <command> <id>"
# Vf.Git.ErrorLine.strip_hints(stderr) :: String.t()            # drops git `hint:` lines
# Vf.Git.RefTx: update(t(), reference, new :: oid(), old :: :absent | {:is, oid()}, msg) :: {:ok, t()} | {:error, Vf.Git.Error.t()}
#               delete(t(), reference, oid(), msg) :: {:ok, t()} | {:error, ...}     # removes reference if it is still at oid
#               commit(t()) :: :ok | {:error, {:moved, reference :: String.t()} | :locked | {:git, Vf.Git.Error.t()}}   # atomic; {:moved, ref} on CAS failure
# Process seam (GitRunner): Vf.Exec, used by Vf.Git.Wrapper only.
```

### Mapped, not built

These planned callbacks are answered by a built callback with the same meaning and another shape. The built callback is the only one, so no second callback answers the same question.

| Planned | Built | Difference |
| --- | --- | --- |
| `root(repo)` | `root/1` | returns `{:ok, path}` and an error outside a repository |
| `head_branch(repo)` | `head/1`, field `branch` | `head/1` also gives `linked?` and `rebasing?`; `branch` is nil when HEAD is detached |
| `rev_parse(repo, rev)` | `ref_tip/2` | the rev is peeled to a commit (`^{commit}`); a missing rev is an error, not `{:ok, nil}` |
| `ref_tx(repo)`, `Vf.Git.RefTx` | `ref_tx/1`, `ref_update/4`, `ref_delete/3`, `ref_commit/2` | the transaction is an opaque term of the wrapper (D-ref). The `Vf.Git.RefTx` module is not built, and its errors are the built ones (`{:moved, ref}`, `:locked`, `{:failed, code, output}`) |
| `notes_read(repo, notes_ref, commit)` | `notes_read/3` | the same |

### Built for the planned surface

These are built in `Vf.Git.Wrapper` and return `Vf.Git.Error.t()` errors. The structs `Vf.Git.RefInfo`, `Vf.Git.ReflogEntry`, `Vf.Git.CommitInfo` and `Vf.Git.NumstatRow` are in vf_interface. Their fields are the ones the callback needs, because the spec gives none.

- Vendored library: `config_get/2` (the effective config: the local value, then the global one, as git reads it; settled by the owner, 2026-12-04), `config_set/3` (local config), `refs/2`, `is_ancestor/3`, `worktrees/1`, `index_tree/1`, `commit_index/3` (`commit-tree` on the index tree), and `worktree_tree/2` (the real index copied to the scratch file, `git add -A` and `git write-tree` with `GIT_INDEX_FILE`).
- Raw git through `Vf.Git.Raw`, because the library lacks the option: `reflog/3` (its `--since`, with the library's arguments and parser), `log_range/3` (several revisions, with the library's parser), `numstat/2` (`--no-renames` and `-z`), and `run/2` (stdout and stderr returned apart).
- `Vf.Git.Errors` maps the error terms: a non-zero exit is `{:failed, code, output}`, a process that could not start is `{:spawn, message}`, a timeout is `:interrupted`, an unreadable output is `{:parse, output}`.

## Design

- Callers pass the repository path and the backend module, so a test can pass a fake once one exists (not built).
- `Vf.Git.Wrapper` runs git through `Vf.Git.Runner`, which runs every process through `Vf.Exec` (ADR-E17).
- `Vf.Git.CLI` refuses every callback with `{:error, {:not_available, _}}` (ADR-E05, exit 2 upstream).
- Errors are tagged tuples. Interrupt, the escape hatch and the write callbacks belong to the planned surface.
- `Vf.Git.RefTx` (built): `update/5` stages a ref change and writes nothing. `commit/1` hands the transaction to its applier. The default applier, `Vf.Git.RefTx.UpdateRef`, runs one `git update-ref --create-reflog -m <message> --stdin`, which compare-and-swaps every ref, so a miss, a held lock or a git failure changes no ref. The test double `Vf.TestSupport.FakeGit` supplies an in-memory applier with the same rule (wave 1). `:absent` means the ref must not exist. `delete/4` removes a ref that is still at the expected oid; git reads the zero id as the new value. Errors are `{:moved, ref}`, `:locked` and `{:git, {output, code}}`. Stdin reaches git through `Vf.Exec` (see its moduledoc).

### Vf.Exec (process seam)

Status: built. The spawn method below was proposed by the implementing agent (2026-12-01) and approved by the owner on 2026-12-01. It replaces the `/usr/bin/env -i` wrapper that ADR-E15 named; ADR-E15 is amended to match.

- Spawn method: each child is `/bin/sh`, started directly by a port (`Port.open({:spawn_executable, "/bin/sh"}, ...)`). The `:env` pairs go to the port as its `:env` option. No pair is ever on argv, so a forge token (`TEA_TOKEN`, `GH_TOKEN`) is not visible to `ps` (NFR-E4, C16 Design and AD-10).
- Environment: the child gets `PATH` and `HOME` from the parent (when set), the `:env` pairs on top, and the stdin path. Every other inherited variable is set to `false` in the port's `:env`, which unsets it there, so the child environment is the same as the one `env -i` gave.
- Stdin is unchanged: the `:input` file path travels as `VF_EXEC_STDIN`, and the script unsets it before it execs the binary.
- Why not keep `env -i`: its `NAME=value` arguments sit on `env`'s argv until `env` execs `/bin/sh`, so a token is visible in that window. Passing the pairs through the port's environment removes that window.
- Timeout: on `:timeout`, `Vf.Exec` sends SIGKILL to the child's process group (`kill -KILL -- -PGID`). The child leads its group, so the processes it started die too and none keeps the output pipe open. The port reports the exit only when the pipe closes, so the wait for that report is bounded (1 s); if the report still does not come, the port is closed. Approved by the owner on 2026-12-01. Not covered: a process that outlives a normal exit and keeps the pipe open holds the call until the timeout (or indefinitely under `:infinity`).
- Test: `Vf.Exec.spawn_spec/4` is pure and its argv holds no pair value. A real child sees the wanted pair and not an unrelated variable of the test process (`apps/vf_git/test/vf/exec_test.exs`).

## Invariants

- I1: Only `Vf.Git.Wrapper` spawns a git process, through `Vf.Exec`. Built, and checked by the tests that run real git; the guard test (GT-11) is not built.
- I2: The behaviour module has no process spawn and no filesystem I/O. `Vf.Git.Wrapper` does I/O through the runner, as the design above says.
- I3 to I5: planned surface only.

## Tests (built)

| ID  | Kind             | Case                                                                                | Assertion                                             | File                                                                            |
| --- | ---------------- | ----------------------------------------------------------------------------------- | ----------------------------------------------------- | ------------------------------------------------------------------------------- |
| B-1 | ExUnit, real git | `head/1`: branch, detached HEAD, linked worktree, stopped rebase, unborn repository | `branch`, `linked?` and `rebasing?` as the state says | `test/vf/git/wrapper_head_test.exs`                                             |
| B-2 | ExUnit, real git | `ref_tip/2`: an existing and a missing ref                                          | the commit id, or `{:error, _}`                       | `test/vf/git/wrapper_head_test.exs`                                             |
| B-3 | ExUnit, real git | `root/1`, from a subdirectory and outside a repository                              | the top-level path, or an error                       | `test/vf/git/wrapper_root_test.exs`                                             |
| B-4 | ExUnit, real git | `config_list/2`, `show_file/3`, and their error cases                               | the entries, the file contents, or `:not_found`       | `test/vf/git/wrapper_read_test.exs`, `test/vf/git/wrapper_read_errors_test.exs` |
| B-5 | ExUnit, real git | `status/1` in a clone of a bare remote                                              | ok, and the pushed commit reaches the remote          | `test/vf/git/wrapper_remote_test.exs`                                           |
| B-6 | ExUnit           | `Vf.Git.CLI` refuses every callback                                                 | `{:error, {:not_available, _}}`                       | `test/vf/git/cli_read_test.exs`, `test/vf/git/cli_test.exs`                     |
| B-7 | ExUnit           | `impl/1` maps `:wrapper` and `:cli`                                                 | the module names                                      | `test/vf/git/backend_test.exs`                                                  |
| B-8 | ExUnit           | `GitDirs` arguments and output parsing                                              | the two dirs, or an error                             | `test/vf/git/commands/git_dirs_test.exs`                                        |

### Conformance cases (GT, built)

Written as ExUnit in `apps/vf_git/test/conformance/`, against `Vf.Git.Wrapper`, with real git. Each case asserts one callback's result and covers its error case. GT-10 is not here: the acceptance line omits it (see Review findings).

| ID | Callback | Assertion | Error case | File |
| --- | --- | --- | --- | --- |
| GT-1 | `config_get/2` | the effective value (local, then global); nil for an unset key | a key with no section; outside a repository | `conformance/config_test.exs` |
| GT-2 | `config_set/3` | writes the local value, and a second write replaces it | outside a repository | `conformance/config_test.exs` |
| GT-3 | `refs/2` | the refs under the pattern, with their commits; no match is `[]` | outside a repository | `conformance/refs_test.exs` |
| GT-4 | `reflog/3` | newest first, with the whole subject; `since` keeps the later entries | a missing reference | `conformance/refs_test.exs` |
| GT-5 | `log_range/3` | commits of every include, minus the exclude; an empty include is `[]` | an unknown commit; a missing directory (spawn) | `conformance/history_test.exs` |
| GT-6 | `numstat/2` | added and deleted lines per path; binary is nil; a rename is a delete and an add | an unknown range | `conformance/history_test.exs` |
| GT-7 | `is_ancestor/3` | true for an ancestor; false for a diverged commit and for a descendant | an unknown commit | `conformance/history_test.exs` |
| GT-8 | `worktrees/1` | the main checkout and each linked worktree | outside a repository | `conformance/history_test.exs` |
| GT-9 | `commit_index/3` | a commit on the parent with the index tree; no ref moves; nil parent makes a root | an unknown parent | `conformance/trees_test.exs` |
| GT-11 | guard | no module in `lib/` starts a process except `Vf.Exec` | (app-wide) | `vf/git/spawn_guard_test.exs` (built earlier) |
| GT-12 | `index_tree/1` | the tree of the index, not of the working tree | outside a repository | `conformance/trees_test.exs` |
| GT-13 | `worktree_tree/2` | every working-tree path; the real index is unchanged; no index yet starts empty | a scratch path in a missing directory (spawn) | `conformance/trees_test.exs` |
| GT-14 | `run/2` | the status, and stdout and stderr apart; the handle's PATH chooses git | a missing directory (spawn) | `conformance/run_test.exs` |

## Non-functional requirements

- NFR-C15-1: Compiles with `mix compile --warnings-as-errors`; no native code (NFR-E2, ADR-E05).
- NFR-C15-3: Source ≤ 1,500 lines.

## Acceptance (built subset)

- [x] B-1 to B-8 pass, and `vf_git` is at 100% lines and functions (`mix coveralls`, enforced by the quality gate, NFR-E1).
- [x] Built 2026-12-03: B-6 (`Vf.Git.CLI` refuses every callback, `test/vf/git/cli_test.exs`), B-7 (`Vf.Git.impl/1`, `test/vf/git_test.exs`). B-1 to B-5 are covered by `test/vf/git/wrapper_test.exs`, under the names of its tests. B-8's parsing is inside `head/1`, because this build has no `GitDirs` module.
- [x] I1's guard test (GT-11, app-wide, NFR-E4) is built as `test/vf/git/spawn_guard_test.exs`.
- [x] Built 2026-12-03: GT-1 to GT-9 and GT-12 to GT-14 (the GT table), in `apps/vf_git/test/conformance/`. GT-11 is the guard `test/vf/git/spawn_guard_test.exs`. GT-10 is not built: the acceptance line omits it, as the spec does (see Review findings).
- [ ] Callers can run their unit tests on a fake backend: not built.

## Out of scope (this build)

The planned callbacks that "Mapped, not built" lists, the git2 backend (dropped, ADR-E05), any git process outside `Vf.Git.Wrapper`, and policy reads. Also not built from the planned surface: the `Vf.Git.RefTx` module, the helpers `Vf.Git.Lifecycle`, `Vf.Git.reflog_message/2` and `Vf.Git.ErrorLine.strip_hints/1`, the shared conformance macro and `Vf.TestSupport.FakeGit`. `:interrupted` is returned only when the timeout stops git; an interrupt from the user is not handled.

## Migration notes

- Crate `vibe_git` becomes app `vf_git`; the trait becomes the behaviour `Vf.Git.Backend` (ADR-E01, ADR-E12, ARCHITECTURE §3).
- `trait GitRepo` becomes the behaviour `Vf.Git.Backend`, with the handle as the first argument, not `&self` (ARCHITECTURE §3; ADR-E05).
- `trait RefTxn` is not in ARCHITECTURE §3, so it becomes the plain module `Vf.Git.RefTx` (ARCHITECTURE §3 rule).
- `trait GitRunner` becomes `Vf.Exec` (ARCHITECTURE §3, the `ProcessRunner` row; NFR-E4).
- `&mut self` and `Box<Self>` in `RefTxn`: `update` returns the new transaction, and `commit` takes it by value (ADR-E02, no ownership model).
- `Drop` of an uncommitted `RefTxn` becomes "nothing is applied until commit" (ADR-E02).
- `Result` and `thiserror` become tagged tuples (ADR-E02). `GitError` and `RefTxError` keep their variant names as tuples and atoms.
- `GitOutput` becomes a map (rule: `Output`), and `OldValue` becomes `:absent | {:is, oid}` (ADR-E02).
- `regex` becomes `Regex` from stdlib (ADR-E02).
- `#[macro_export] macro_rules! git_conformance` becomes the `__using__/1` macro of `Vf.Git.Conformance` (ADR-E02). Not built.
- Git tree ids remain git object ids, compared exactly. They are not ADR-E04 hashes, so GT-13 keeps exact equality (REQUIREMENTS §4).
- The reflog reason string `vf: <command> <id>` is unchanged (REQUIREMENTS F-4; ADR-E05).
- The conformance kind is written as ExUnit, which runs real git (NFR-E3). The GT suite runs against `Vf.Git.Wrapper` only. The shared `__using__/1` macro and FakeGit are not built.
- Coverage: 100% lines and functions (NFR-E1, ADR-E09).
- The gap IDs in "Gaps owned" keep their Rust trait names (for example `C4-reftx`, `RefTxn`), because gap IDs are kept unchanged (migration rule 1).

## Review findings

- Amended (owner, 2026-12-01): the spec describes the built `Vf.Git.Backend`. The Rust surface is kept under "Planned surface (not built)". The Review findings below are unchanged; the decisions they name are still open unless a line says otherwise.
- ARCHITECTURE §1 shows vf_config depending only on vf_schema. C15 lists `vibe_config` as a user of `GitRepo`, and the handover `vf_config.md` depends on `vibe_git`. Owner decision.
- Lifecycle helpers: C15 places them (`keys_for`, `rename_keys`, `drop_keys`, `check_slug`) in vf_git. ARCHITECTURE §2 places topic lifecycle keys in vf_repo, and vf_git only holds reflog reasons and ref transactions. Owner decision.
- `RefTxn` and `GitRunner` are traits not in ARCHITECTURE §3. This migration maps them to a plain module and to `Vf.Exec` by the ARCHITECTURE §3 rule. Owner decision to confirm.
- Acceptance omits GT-10 ("GT-1..GT-9, GT-11..GT-14"). The Rust spec gives no reason. The line is kept as written. Owner of C15 to decide. The 2026-12-03 build leaves GT-10 out too, and numbers the other cases as the line does.
- The conformance suite must run for `Vf.Git.Wrapper` (vf_git) and `Vf.TestSupport.FakeGit` (vf_testsupport). The handover says they share it. ARCHITECTURE §2 does not say where it lives. Owner decision.
- Handover `vf_git.md` says "Behaviour only: no process, no fs", but ARCHITECTURE §2 puts `Vf.Git.Wrapper`, the only spawn site, in vf_git. Handover fix.
- Handover `vf_git.md` "Used by" lists `vibe_git2` (planned, not built, ADR-E05) and the Rust fake. Handover fix.
- NFR-C15-3 (source ≤ 1,500 lines) has no NFR-E row in REQUIREMENTS §2, as with NFR-C12-2. Owner decision.
- Handover `vf_git.md` "Done when" says 100% line coverage. NFR-E1 and ADR-E09 require lines and functions.
- The git2 backend cannot exist without a NIF (ADR-E05 open question 2). The `vibe_git2` row in the handover depends on that answer. Resolved: git2 is dropped (ADR-E05, owner).
