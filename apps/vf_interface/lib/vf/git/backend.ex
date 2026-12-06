defmodule Vf.Git.Backend do
  @moduledoc """
  Behaviour for the git backend (vf_interface §4): the seam between the apps that read
  git and the implementations that run it.

  Implementations: `Vf.Git.Wrapper` in vf_git, the working backend, and a `cli` stub
  that refuses every call (`Vf.Git.CLI`, not built yet). Callers pass the repository
  handle (see `handle/2`) and the backend module, and never depend on an implementation.

  The callbacks from `config_get/2` to `run/2` are the planned surface of C15. Their errors
  are `Vf.Git.Error.t()`, or the refusal of the `cli` stub. The module function `impl/1` is not
  part of this behaviour.
  """

  @type path :: Path.t()
  @typedoc "The environment the caller gives. Its PATH finds git (DR-I4)."
  @type env :: %{String.t() => String.t()}
  @typedoc "What every callback takes: the repository path and the environment."
  @type handle :: %{path: path(), env: env()}
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @typedoc "An opaque ref transaction, owned by the implementation."
  @type ref_tx :: term()
  @typedoc "A hex object id."
  @type oid :: String.t()
  @typedoc "A revision range, such as `base..head`."
  @type range :: String.t()
  @typedoc "What `run/2` returns: git's exit status, and its output on each stream."
  @type output :: %{status: non_neg_integer(), stdout: binary(), stderr: binary()}
  @typedoc """
  The error of a planned callback: a `Vf.Git.Error.t()`, or the refusal of the `cli` stub
  (`{:not_available, message}`, R2), which is not a git failure.
  """
  @type error :: Vf.Git.Error.t() | {:not_available, String.t()}

  @doc "Returns the handle of a repository: its working directory, and the environment that finds git."
  @spec handle(path(), env()) :: handle()
  def handle(path, env \\ %{}), do: %{path: path, env: env}

  @callback status(handle :: handle()) :: {:ok, term()} | {:error, term()}
  @callback root(handle :: handle()) :: {:ok, String.t()} | {:error, term()}
  @callback head(handle :: handle()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(handle :: handle(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(handle :: handle(), pattern :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(handle :: handle(), ref :: String.t(), file :: String.t()) ::
              {:ok, String.t()} | {:error, term()}
  @callback ref_tx(handle :: handle()) :: {:ok, ref_tx()} | {:error, term()}
  @callback ref_update(tx :: ref_tx(), reference :: String.t(), new :: String.t(), old :: :absent | String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_delete(tx :: ref_tx(), reference :: String.t(), old :: String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_commit(tx :: ref_tx(), message :: String.t()) :: :ok | {:error, term()}
  @callback notes_read(handle :: handle(), notes_ref :: String.t(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_list(handle :: handle(), notes_ref :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback patch_id(handle :: handle(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_add(handle :: handle(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) ::
              :ok | {:error, term()}
  @callback init(handle :: handle(), branch :: String.t()) :: :ok | {:error, term()}
  # Clones `url` into `dest`, which is an absolute path. The handle's path is the directory git runs in.
  @callback clone(handle :: handle(), url :: String.t(), dest :: path()) ::
              {:ok, path()} | {:error, term()}
  # Makes `branch` the checked-out branch, as `git switch` does. A local branch of that name that does
  # not exist yet is created from the one remote-tracking branch of that name.
  @callback switch(handle :: handle(), branch :: String.t()) :: :ok | {:error, term()}
  @callback add(handle :: handle(), paths :: [String.t()]) :: :ok | {:error, term()}
  @callback unstage(handle :: handle(), paths :: [String.t()]) :: :ok | {:error, term()}
  @callback commit(handle :: handle(), message :: String.t(), allow_empty :: boolean()) ::
              {:ok, String.t()} | {:error, term()}
  @callback detach(handle :: handle(), commit :: String.t()) :: :ok | {:error, term()}
  @callback cherry_pick(handle :: handle(), commit :: String.t()) :: {:ok, String.t()} | {:error, term()}

  # The planned surface. `config_get` reads the effective config (local, then global).
  # `config_set` and `config_list` use the local config.
  @callback config_get(handle :: handle(), key :: String.t()) ::
              {:ok, String.t() | nil} | {:error, error()}
  @callback config_set(handle :: handle(), key :: String.t(), value :: String.t()) ::
              :ok | {:error, error()}
  @callback refs(handle :: handle(), pattern :: String.t()) ::
              {:ok, [Vf.Git.RefInfo.t()]} | {:error, error()}
  # `since` is a date that git accepts, such as `2 weeks ago`. nil lists every entry.
  @callback reflog(handle :: handle(), reference :: String.t(), since :: String.t() | nil) ::
              {:ok, [Vf.Git.ReflogEntry.t()]} | {:error, error()}
  # The commits reachable from `include` and not from `exclude`. An empty `include` lists nothing.
  @callback log_range(handle :: handle(), include :: [oid()], exclude :: [oid()]) ::
              {:ok, [Vf.Git.CommitInfo.t()]} | {:error, error()}
  @callback numstat(handle :: handle(), range :: range()) ::
              {:ok, [Vf.Git.NumstatRow.t()]} | {:error, error()}
  @callback is_ancestor(handle :: handle(), ancestor :: oid(), descendant :: oid()) ::
              {:ok, boolean()} | {:error, error()}
  @callback worktrees(handle :: handle()) :: {:ok, [path()]} | {:error, error()}
  # A commit of the tree of the real index, on `parent` (nil for a root commit). It moves no ref.
  @callback commit_index(handle :: handle(), parent :: oid() | nil, message :: String.t()) ::
              {:ok, oid()} | {:error, error()}
  # The same commit, made with the commit-tree signing arguments `flags`: `-S`, `-S<keyid>` or
  # `--no-gpg-sign`, as `Vf.Sign.commit_tree_flag/3` gives them. It moves no ref.
  @callback commit_index_signed(
              handle :: handle(),
              parent :: oid() | nil,
              message :: String.t(),
              flags :: [String.t()]
            ) :: {:ok, oid()} | {:error, error()}
  # The signature status of a commit, as git's `%G?` letter: G, B, U, X, Y, R, E or N.
  @callback commit_signature(handle :: handle(), commit :: String.t()) ::
              {:ok, String.t()} | {:error, error()}
  # The tree of the real index, as `git write-tree` records it.
  @callback index_tree(handle :: handle()) :: {:ok, oid()} | {:error, error()}
  # The tree of the working tree. `scratch` is the path of a scratch index file; the real index is not changed.
  @callback worktree_tree(handle :: handle(), scratch :: path()) ::
              {:ok, oid()} | {:error, error()}
  # Runs git with the given arguments. A non-zero exit is `{:ok, output}` with its status.
  @callback run(handle :: handle(), args :: [String.t()]) ::
              {:ok, output()} | {:error, error()}
  # Fetches `remote` (a name, such as `origin`) into its remote-tracking refs. No local branch moves.
  @callback fetch(handle :: handle(), remote :: String.t()) :: :ok | {:error, error()}
  # Rebases the branch that HEAD names onto `upstream` (a revision), in the worktree of the handle.
  # `:done` when the rebase finished, `:stopped` when a conflict stopped it and it is in progress.
  @callback rebase_start(handle :: handle(), upstream :: String.t()) ::
              {:ok, :done | :stopped} | {:error, error()}
  # Goes on with a stopped rebase, as `git rebase --continue` does, with the same results.
  @callback rebase_continue(handle :: handle()) :: {:ok, :done | :stopped} | {:error, error()}
  # Undoes a rebase that is in progress, as `git rebase --abort` does. The branch goes back to where it was.
  @callback rebase_abort(handle :: handle()) :: :ok | {:error, error()}
  # Fast-forwards the branch that HEAD names, in the worktree of the handle, to `upstream`, as
  # `git merge --ff-only` does. A branch that `upstream` does not extend is git's error, and it does not move.
  @callback merge_ff(handle :: handle(), upstream :: String.t()) :: :ok | {:error, error()}
  # Creates the annotated tag `tag` on HEAD, with `message`, as `git tag -a` does. A tag that exists is
  # git's error, and no tag moves.
  @callback tag_create(handle :: handle(), tag :: String.t(), message :: String.t()) ::
              :ok | {:error, error()}
end
