defmodule Vf.Flow.Worktree do
  @moduledoc """
  The worktrees of the topic branches (C11): each topic is checked out at `.wt/<branch>` under the
  root of the repository, and `.wt/` is excluded from git through `info/exclude` of the repository.

  Worktree commands go through `Vf.Flow.Store.run/3`, because the backend has no callback for them.
  """

  alias Vf.Flow.{FlowError, Store, TopicType}
  alias Vf.Pipeline.Repo

  @excluded ".wt/"

  @doc "Returns the absolute path where the worktree of `branch`, of the topic type `type`, goes."
  @spec path(Repo.t(), TopicType.t(), String.t()) :: Path.t()
  def path(%Repo{root: root}, type, branch),
    do: Path.join(root, TopicType.worktree_dir(type, branch))

  @doc "Adds `.wt/` to the exclude file of the repository, when it is not there yet."
  @spec exclude(Repo.t()) :: :ok | {:error, FlowError.t()}
  def exclude(repo) do
    with {:ok, file} <- Store.git_path(repo, "info/exclude") do
      current = read(file)

      if @excluded in String.split(current, "\n"),
        do: :ok,
        else: write(file, current <> @excluded <> "\n")
    end
  end

  @doc "Checks out `branch` in a new worktree at `path`."
  @spec add(Repo.t(), Path.t(), String.t()) :: :ok | {:error, FlowError.t()}
  def add(repo, path, branch) do
    _created = File.mkdir_p(Path.dirname(path))

    with {:ok, _output} <- Store.run(repo, ["worktree", "add", path, branch]), do: :ok
  end

  @doc "Removes the worktree at `path`. `force` removes it with changes in it."
  @spec remove(Repo.t(), Path.t(), boolean()) :: :ok | {:error, FlowError.t()}
  def remove(repo, path, force) do
    flags = if force, do: ["--force"], else: []

    with {:ok, _output} <- Store.run(repo, ["worktree", "remove" | flags] ++ [path]), do: :ok
  end

  @doc "Moves the worktree at `from` to `to`."
  @spec move(Repo.t(), Path.t(), Path.t()) :: :ok | {:error, FlowError.t()}
  def move(repo, from, to) do
    _created = File.mkdir_p(Path.dirname(to))

    with {:ok, _output} <- Store.run(repo, ["worktree", "move", from, to]), do: :ok
  end

  defp read(file) do
    case File.read(file) do
      {:ok, text} -> text
      {:error, _reason} -> ""
    end
  end

  defp write(file, text) do
    _created = File.mkdir_p(Path.dirname(file))

    case File.write(file, text) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed("could not write #{file}", reason)}
    end
  end
end
