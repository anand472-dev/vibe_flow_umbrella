# C15 vf_git

Migrated from C15-vibe_git.md (Rust build). Elixir app(s): vf_git, behaviour `Vf.Git.Backend`.

App: `vf_git`. Group: C15. Kind: behaviour (`Vf.Git.Backend`). Status: built in part, amended (owner, 2026-12-01). This build implements the read callbacks in the Public API below. The Rust surface is listed under "Planned surface (not built)" and is not in this build.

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

## Planned surface (not built)

The Rust surface below is kept as the target. None of it is in this build. Callers that need it must wait for it or use the built callbacks.

```elixir
defmodule Vf.Git.Backend do
  @type repo :: term()                                  # the backend handle; Vf.Git.Wrapper keeps the repository root
  @type oid :: String.t()                               # hex object id
  @callback root(repo()) :: Path.t()
  @callback head_branch(repo()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}
  @callback rev_parse(repo(), rev :: String.t()) :: {:ok, oid() | nil} | {:error, Vf.Git.Error.t()}
  @callback config_get(repo(), key :: String.t()) :: {:ok, String.t() | nil} | {:error, Vf.Git.Error.t()}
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

## Non-functional requirements

- NFR-C15-1: Compiles with `mix compile --warnings-as-errors`; no native code (NFR-E2, ADR-E05).
- NFR-C15-3: Source ≤ 1,500 lines.

## Acceptance (built subset)

- [x] B-1 to B-8 pass, and `vf_git` is at 100% lines and functions (`mix coveralls`, enforced by the quality gate, NFR-E1).
- [x] Built 2026-12-03: B-6 (`Vf.Git.CLI` refuses every callback, `test/vf/git/cli_test.exs`), B-7 (`Vf.Git.impl/1`, `test/vf/git_test.exs`). B-1 to B-5 are covered by `test/vf/git/wrapper_test.exs`, under the names of its tests. B-8's parsing is inside `head/1`, because this build has no `GitDirs` module.
- [x] I1's guard test (GT-11, app-wide, NFR-E4) is built as `test/vf/git/spawn_guard_test.exs`.
- [ ] GT-1 to GT-14 (the planned surface and its conformance suite): not built, and out of scope for this build (see "Out of scope").
- [ ] Callers can run their unit tests on a fake backend: not built.

## Out of scope (this build)

The planned surface above, the git2 backend (dropped, ADR-E05), any git process outside `Vf.Git.Wrapper`, and policy reads.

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
- The conformance kind is written as ExUnit with the conformance suite, which runs real git for the CLI (NFR-E3). Not built.
- Coverage: 100% lines and functions (NFR-E1, ADR-E09).
- The gap IDs in "Gaps owned" keep their Rust trait names (for example `C4-reftx`, `RefTxn`), because gap IDs are kept unchanged (migration rule 1).

## Review findings

- Amended (owner, 2026-12-01): the spec describes the built `Vf.Git.Backend`. The Rust surface is kept under "Planned surface (not built)". The Review findings below are unchanged; the decisions they name are still open unless a line says otherwise.
- ARCHITECTURE §1 shows vf_config depending only on vf_schema. C15 lists `vibe_config` as a user of `GitRepo`, and the handover `vf_config.md` depends on `vibe_git`. Owner decision.
- Lifecycle helpers: C15 places them (`keys_for`, `rename_keys`, `drop_keys`, `check_slug`) in vf_git. ARCHITECTURE §2 places topic lifecycle keys in vf_repo, and vf_git only holds reflog reasons and ref transactions. Owner decision.
- `RefTxn` and `GitRunner` are traits not in ARCHITECTURE §3. This migration maps them to a plain module and to `Vf.Exec` by the ARCHITECTURE §3 rule. Owner decision to confirm.
- Acceptance omits GT-10 ("GT-1..GT-9, GT-11..GT-14"). The Rust spec gives no reason. The line is kept as written. Owner of C15 to decide.
- The conformance suite must run for `Vf.Git.Wrapper` (vf_git) and `Vf.TestSupport.FakeGit` (vf_testsupport). The handover says they share it. ARCHITECTURE §2 does not say where it lives. Owner decision.
- Handover `vf_git.md` says "Behaviour only: no process, no fs", but ARCHITECTURE §2 puts `Vf.Git.Wrapper`, the only spawn site, in vf_git. Handover fix.
- Handover `vf_git.md` "Used by" lists `vibe_git2` (planned, not built, ADR-E05) and the Rust fake. Handover fix.
- NFR-C15-3 (source ≤ 1,500 lines) has no NFR-E row in REQUIREMENTS §2, as with NFR-C12-2. Owner decision.
- Handover `vf_git.md` "Done when" says 100% line coverage. NFR-E1 and ADR-E09 require lines and functions.
- The git2 backend cannot exist without a NIF (ADR-E05 open question 2). The `vibe_git2` row in the handover depends on that answer. Resolved: git2 is dropped (ADR-E05, owner).
