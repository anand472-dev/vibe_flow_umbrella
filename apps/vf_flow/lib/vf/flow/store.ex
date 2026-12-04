defmodule Vf.Flow.Store do
  @moduledoc """
  The git reads and writes of the flow verbs. Every call goes through the repository's backend
  (`Vf.Git.Backend`) on its handle, and every failure is returned as a `Vf.Flow.FlowError`.

  A ref change is a transaction: `transact/3` adds the operations to one `ref_tx` and commits them
  with the reflog message of the run. Worktrees, the `gitflow.*` keys and the git paths go through
  `run/3` and the config callbacks, because the backend has no callback for them.
  """

  alias Vf.Flow.FlowError
  alias Vf.Git.{Backend, CommitInfo}
  alias Vf.Pipeline.Repo

  @typedoc "One ref operation of a transaction: a create, an update or a delete."
  @type ref_op ::
          {:create, String.t(), String.t()}
          | {:update, String.t(), String.t(), String.t()}
          | {:delete, String.t(), String.t()}

  # `git config --unset-all` exits 5 when the key is not set.
  @unset_absent 5

  @doc "Returns the `{key, value}` pairs of the local config whose key matches `pattern`."
  @spec config(Repo.t(), String.t()) ::
          {:ok, [{String.t(), String.t()}]} | {:error, FlowError.t()}
  def config(%Repo{backend: backend, handle: handle}, pattern) do
    case backend.config_list(handle, pattern) do
      {:ok, entries} ->
        {:ok, entries}

      {:error, reason} ->
        {:error, FlowError.failed("could not read the repository settings", reason)}
    end
  end

  @doc "Sets `key` to `value` in the local config."
  @spec config_set(Repo.t(), String.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def config_set(%Repo{backend: backend, handle: handle}, key, value) do
    case backend.config_set(handle, key, value) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not write #{key}", reason)}
    end
  end

  @doc "Sets each `{key, value}` pair in the local config, in order. It stops at the first failure."
  @spec config_set_all(Repo.t(), [{String.t(), String.t()}]) :: :ok | {:error, FlowError.t()}
  def config_set_all(repo, pairs) do
    Enum.reduce_while(pairs, :ok, fn {key, value}, :ok ->
      case config_set(repo, key, value) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  @doc "Removes `key` from the local config. A key that is not set is removed already."
  @spec config_unset(Repo.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def config_unset(repo, key) do
    with {:ok, _output} <-
           run(repo, ["config", "--local", "--unset-all", key], [0, @unset_absent]),
         do: :ok
  end

  @doc "Returns the commit that the local branch `branch` points at, or `nil` when it does not exist."
  @spec tip(Repo.t(), String.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def tip(%Repo{} = repo, branch), do: resolve(repo, "refs/heads/" <> branch)

  @doc """
  Returns the commit that the remote's HEAD names, which a clone keeps as `refs/remotes/origin/HEAD`, or
  `nil` when the clone knows none. The branch that HEAD names does not have to exist locally.
  """
  @spec remote_head(Repo.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def remote_head(%Repo{} = repo), do: resolve(repo, "refs/remotes/origin/HEAD")

  @doc "Returns the commit that HEAD names, or `nil` when HEAD names no commit yet."
  @spec head_commit(Repo.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def head_commit(repo) do
    with {:ok, output} <- run(repo, ["rev-parse", "--verify", "--quiet", "HEAD"], [0, 1]) do
      case String.trim(output) do
        "" -> {:ok, nil}
        commit -> {:ok, commit}
      end
    end
  end

  @doc """
  Makes a commit of the index, with no parent, and returns it. No ref moves, and no hook runs.
  """
  @spec commit_index(Repo.t(), String.t()) :: {:ok, String.t()} | {:error, FlowError.t()}
  def commit_index(%Repo{backend: backend, handle: handle}, message) do
    case backend.commit_index(handle, nil, message) do
      {:ok, commit} -> {:ok, commit}
      {:error, reason} -> {:error, FlowError.failed("could not make a commit", reason)}
    end
  end

  @doc "Returns the names of the local branches."
  @spec branches(Repo.t()) :: {:ok, [String.t()]} | {:error, FlowError.t()}
  def branches(repo) do
    with {:ok, refs} <- refs(repo, "refs/heads/") do
      {:ok, Enum.map(refs, &String.replace_prefix(&1.name, "refs/heads/", ""))}
    end
  end

  @doc "Returns the branch that HEAD names in the repository, or `nil` when HEAD is detached."
  @spec head_branch(Repo.t()) :: {:ok, String.t() | nil} | {:error, FlowError.t()}
  def head_branch(%Repo{backend: backend, handle: handle}) do
    case backend.head(handle) do
      {:ok, %{branch: branch}} -> {:ok, branch}
      {:error, reason} -> {:error, FlowError.failed("could not read HEAD", reason)}
    end
  end

  @doc "Returns the worktrees of the repository as a map from each checked-out branch to its absolute path."
  @spec worktrees(Repo.t()) :: {:ok, %{String.t() => Path.t()}} | {:error, FlowError.t()}
  def worktrees(%Repo{backend: backend, handle: handle}) do
    case backend.worktrees(handle) do
      {:ok, paths} -> checked_out(backend, handle, paths)
      {:error, reason} -> {:error, FlowError.failed("could not list the worktrees", reason)}
    end
  end

  @doc """
  Returns the absolute path of the main worktree, the one the repository was made in. Git lists it
  first, whichever worktree the call runs in.
  """
  @spec main_worktree(Repo.t()) :: {:ok, Path.t()} | {:error, FlowError.t()}
  def main_worktree(%Repo{backend: backend, handle: handle}) do
    case backend.worktrees(handle) do
      {:ok, [main | _paths]} -> {:ok, Path.expand(main)}
      {:error, reason} -> {:error, FlowError.failed("could not list the worktrees", reason)}
    end
  end

  @doc "Returns whether `ancestor` is an ancestor of `descendant`, or the same commit."
  @spec ancestor?(Repo.t(), String.t(), String.t()) :: {:ok, boolean()} | {:error, FlowError.t()}
  def ancestor?(%Repo{backend: backend, handle: handle}, ancestor, descendant) do
    case backend.is_ancestor(handle, ancestor, descendant) do
      {:ok, answer} -> {:ok, answer}
      {:error, reason} -> {:error, FlowError.failed("could not compare two commits", reason)}
    end
  end

  @doc "Returns the commits reachable from `include` and not from `exclude`, newest first."
  @spec log_range(Repo.t(), String.t(), String.t()) ::
          {:ok, [CommitInfo.t()]} | {:error, FlowError.t()}
  def log_range(%Repo{backend: backend, handle: handle}, include, exclude) do
    case backend.log_range(handle, [include], [exclude]) do
      {:ok, commits} -> {:ok, commits}
      {:error, reason} -> {:error, FlowError.failed("could not list the commits", reason)}
    end
  end

  @doc """
  Commits the ref operations `ops` as one transaction, with `message` in the reflog. Nothing moves
  when the transaction fails.
  """
  @spec transact(Repo.t(), [ref_op()], String.t()) :: :ok | {:error, FlowError.t()}
  def transact(%Repo{backend: backend, handle: handle}, ops, message) do
    with {:ok, tx} <- tx_result(backend.ref_tx(handle), "could not open a ref transaction"),
         {:ok, tx} <- add_ops(backend, tx, ops) do
      tx_result(backend.ref_commit(tx, message), "could not move the branches")
    end
  end

  @doc """
  Runs git in the repository with `args`, and returns its standard output when its exit status is
  one of `accepted`.
  """
  @spec run(Repo.t(), [String.t()], [non_neg_integer()]) ::
          {:ok, String.t()} | {:error, FlowError.t()}
  def run(%Repo{backend: backend, handle: handle}, args, accepted \\ [0]) do
    run_on(backend, handle, args, accepted)
  end

  @doc "Runs git with `args` in the worktree at `path`, and returns its standard output when it exits 0."
  @spec run_at(Repo.t(), Path.t(), [String.t()]) :: {:ok, String.t()} | {:error, FlowError.t()}
  def run_at(%Repo{backend: backend, handle: handle}, path, args) do
    run_on(backend, %{handle | path: path}, args, [0])
  end

  @doc "Returns the absolute path of the git file or directory `name`, such as `hooks` or `info/exclude`."
  @spec git_path(Repo.t(), String.t()) :: {:ok, Path.t()} | {:error, FlowError.t()}
  def git_path(%Repo{root: root} = repo, name) do
    with {:ok, output} <- run(repo, ["rev-parse", "--git-path", name]) do
      {:ok, Path.expand(String.trim(output), root)}
    end
  end

  # The commit of the ref `ref` when it exists. A symbolic ref resolves to the commit it names.
  defp resolve(repo, ref) do
    with {:ok, refs} <- refs(repo, ref) do
      {:ok, Enum.find_value(refs, &(&1.name == ref && &1.oid))}
    end
  end

  defp refs(%Repo{backend: backend, handle: handle}, pattern) do
    case backend.refs(handle, pattern) do
      {:ok, refs} -> {:ok, refs}
      {:error, reason} -> {:error, FlowError.failed("could not list the branches", reason)}
    end
  end

  defp checked_out(backend, handle, paths) do
    Enum.reduce_while(paths, {:ok, %{}}, fn path, {:ok, acc} ->
      case backend.head(Backend.handle(path, handle.env)) do
        {:ok, %{branch: nil}} ->
          {:cont, {:ok, acc}}

        {:ok, %{branch: branch}} ->
          {:cont, {:ok, Map.put(acc, branch, Path.expand(path))}}

        {:error, reason} ->
          {:halt, {:error, FlowError.failed("could not read the worktree", reason)}}
      end
    end)
  end

  defp add_ops(backend, tx, ops) do
    Enum.reduce_while(ops, {:ok, tx}, fn op, {:ok, tx} ->
      case tx_result(add_op(backend, tx, op), "could not stage a branch move") do
        {:ok, tx} -> {:cont, {:ok, tx}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp add_op(backend, tx, {:create, ref, new}), do: backend.ref_update(tx, ref, new, :absent)
  defp add_op(backend, tx, {:update, ref, new, old}), do: backend.ref_update(tx, ref, new, old)
  defp add_op(backend, tx, {:delete, ref, old}), do: backend.ref_delete(tx, ref, old)

  defp tx_result({:ok, value}, _context), do: {:ok, value}
  defp tx_result(:ok, _context), do: :ok
  defp tx_result({:error, reason}, context), do: {:error, FlowError.failed(context, reason)}

  # A failed call is named by its first two words, such as `worktree add`, and never by the whole command line.
  defp run_on(backend, handle, args, accepted) do
    verb = args |> Enum.take(2) |> Enum.join(" ")

    case backend.run(handle, args) do
      {:ok, %{status: status, stdout: stdout, stderr: stderr}} ->
        if status in accepted,
          do: {:ok, stdout},
          else: {:error, FlowError.failed("#{verb} failed", {:failed, status, stdout <> stderr})}

      {:error, reason} ->
        {:error, FlowError.failed("#{verb} did not run", reason)}
    end
  end
end
