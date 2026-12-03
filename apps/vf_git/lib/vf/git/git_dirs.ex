defmodule Vf.Git.GitDirs do
  @moduledoc """
  The git directory and the common git directory of a checkout (vf_git spec B-8). One
  `git rev-parse` call gives both. They differ in a linked worktree, where the common
  directory is the main repository's.

  git prints each directory relative to the working directory when it can, so the caller
  expands them before it compares or reads inside them.
  """

  @type dirs :: %{git_dir: String.t(), common_dir: String.t()}

  @doc "Returns the git directory and the common directory, from one rev-parse call."
  @spec read(Git.Config.t()) :: {:ok, dirs()} | {:error, term()}
  def read(config) do
    with {:ok, output} <- Git.rev_parse(git_dir: true, git_common_dir: true, config: config) do
      parse(output)
    end
  end

  @doc "Parses the two lines of rev-parse output: the git directory, then the common directory."
  @spec parse(String.t()) :: {:ok, dirs()} | {:error, {:parse, String.t()}}
  def parse(output) do
    case String.split(output, "\n", trim: true) do
      [git_dir, common_dir] -> {:ok, %{git_dir: git_dir, common_dir: common_dir}}
      _other -> {:error, {:parse, output}}
    end
  end
end
