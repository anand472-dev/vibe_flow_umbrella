defmodule Vf.Composite.Git do
  @moduledoc """
  The git reads and writes of a composite run. Every call goes through the repository's backend
  (`Vf.Git.Backend`) on its handle, and every failure is returned as a `Vf.Flow.FlowError`.

  Ref reads and branch moves go through `Vf.Flow.Store`. The rebase and the fetch have their own
  backend callbacks, because they are the operations this app adds to the backend (C12).
  """

  alias Vf.Flow.{FlowError, Store}
  alias Vf.Pipeline.Repo

  @doc "Returns the commit of the ref `ref`, such as `refs/heads/dev`, or `nil` when it does not exist."
  @spec ref_oid(Repo.t(), String.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def ref_oid(%Repo{backend: backend, handle: handle}, ref) do
    case backend.refs(handle, ref) do
      {:ok, refs} -> {:ok, Enum.find_value(refs, &(&1.name == ref && &1.oid))}
      {:error, reason} -> {:error, FlowError.failed("could not list the branches", reason)}
    end
  end

  @doc "Returns the commit of the local branch `branch`, or `nil` when it does not exist."
  @spec branch_tip(Repo.t(), String.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def branch_tip(repo, branch), do: ref_oid(repo, "refs/heads/" <> branch)

  @doc "Returns the commit of the local branch `branch`, and refuses when the branch does not exist."
  @spec require_branch(Repo.t(), String.t()) :: {:ok, String.t()} | {:error, FlowError.t()}
  def require_branch(repo, branch) do
    case branch_tip(repo, branch) do
      {:ok, nil} -> {:error, FlowError.refused("there is no branch #{branch}")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  @doc "Returns whether `ancestor` is an ancestor of `descendant`, or the same commit."
  @spec ancestor?(Repo.t(), String.t(), String.t()) :: {:ok, boolean()} | {:error, FlowError.t()}
  def ancestor?(repo, ancestor, descendant), do: Store.ancestor?(repo, ancestor, descendant)

  @doc "Returns the worktree path that has `branch` checked out, or `nil` when no worktree has it."
  @spec checked_out_at(Repo.t(), String.t()) :: {:ok, Path.t() | nil} | {:error, FlowError.t()}
  def checked_out_at(repo, branch) do
    with {:ok, worktrees} <- Store.worktrees(repo), do: {:ok, Map.get(worktrees, branch)}
  end

  @doc """
  Returns the commits that `tip` has and `upstream` does not, oldest first. These are the commits a
  rebase of the branch onto `upstream` replays.
  """
  @spec own_commits(Repo.t(), String.t(), String.t()) ::
          {:ok, [String.t()]} | {:error, FlowError.t()}
  def own_commits(repo, tip, upstream) do
    with {:ok, commits} <- Store.log_range(repo, tip, upstream),
         do: {:ok, commits |> Enum.map(& &1.oid) |> Enum.reverse()}
  end

  @doc "Returns the tree of `commit`."
  @spec tree(Repo.t(), String.t()) :: {:ok, String.t()} | {:error, FlowError.t()}
  def tree(repo, commit) do
    with {:ok, output} <- Store.run(repo, ["rev-parse", commit <> "^{tree}"]),
         do: {:ok, String.trim(output)}
  end

  @doc "Moves `ref` from `old` to `new`, as one transaction with `message` in the reflog."
  @spec move(Repo.t(), String.t(), String.t(), String.t(), String.t()) ::
          :ok | {:error, FlowError.t()}
  def move(repo, ref, new, old, message),
    do: Store.transact(repo, [{:update, ref, new, old}], message)

  @doc "Fetches `remote` into its remote-tracking refs. No local branch moves."
  @spec fetch(Repo.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def fetch(%Repo{backend: backend, handle: handle}, remote) do
    case backend.fetch(handle, remote) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not fetch #{remote}", reason)}
    end
  end

  @doc "Returns whether a rebase is in progress in the worktree at `path`."
  @spec rebasing?(Repo.t(), Path.t()) :: {:ok, boolean()} | {:error, FlowError.t()}
  def rebasing?(%Repo{backend: backend, handle: handle}, path) do
    case backend.head(%{handle | path: path}) do
      {:ok, %{rebasing?: rebasing?}} -> {:ok, rebasing?}
      {:error, reason} -> {:error, FlowError.failed("could not read HEAD", reason)}
    end
  end

  @doc "Rebases the branch checked out in the worktree at `path` onto `upstream`. Returns `:done` or `:stopped`."
  @spec rebase_start(Repo.t(), Path.t(), String.t()) ::
          {:ok, :done | :stopped} | {:error, FlowError.t()}
  def rebase_start(repo, path, upstream) do
    %{backend: backend, handle: handle} = at(repo, path)
    rebase_result(backend.rebase_start(handle, upstream), "could not rebase")
  end

  @doc "Goes on with the rebase that stopped in the worktree at `path`. Returns `:done` or `:stopped`."
  @spec rebase_continue(Repo.t(), Path.t()) :: {:ok, :done | :stopped} | {:error, FlowError.t()}
  def rebase_continue(repo, path) do
    %{backend: backend, handle: handle} = at(repo, path)
    rebase_result(backend.rebase_continue(handle), "could not continue the rebase")
  end

  @doc "Undoes the rebase in progress in the worktree at `path`, which puts the branch back."
  @spec rebase_abort(Repo.t(), Path.t()) :: :ok | {:error, FlowError.t()}
  def rebase_abort(repo, path) do
    %{backend: backend, handle: handle} = at(repo, path)

    case backend.rebase_abort(handle) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not abort the rebase", reason)}
    end
  end

  @doc """
  Puts the branch checked out in the worktree at `path` back on `commit`, and its files with it. This
  undoes a rebase that has finished. Git refuses when a file that the move would change has a local
  change, so nothing that is not committed is lost.
  """
  @spec reset_keep(Repo.t(), Path.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def reset_keep(repo, path, commit) do
    with {:ok, _output} <- Store.run_at(repo, path, ["reset", "--keep", "--quiet", commit]),
         do: :ok
  end

  @doc """
  Fast-forwards the branch checked out in the worktree at `path` to `upstream`, as `git merge --ff-only`
  does. The branch is moved by git in its worktree, so the files follow it. A branch that `upstream`
  does not extend is git's error, and nothing moves.
  """
  @spec merge_ff(Repo.t(), Path.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def merge_ff(%Repo{backend: backend, handle: handle}, path, upstream) do
    case backend.merge_ff(%{handle | path: path}, upstream) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error, FlowError.failed("could not fast-forward to #{upstream}", reason)}
    end
  end

  # The handle of the worktree at `path`, with the environment of the repository.
  defp at(%Repo{backend: backend, handle: handle}, path),
    do: %{backend: backend, handle: %{handle | path: path}}

  defp rebase_result({:ok, outcome}, _context), do: {:ok, outcome}
  defp rebase_result({:error, reason}, context), do: {:error, FlowError.failed(context, reason)}
end
