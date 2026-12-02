defmodule Vf.Config.TestRepo do
  @moduledoc """
  Builds temporary git repositories and user files for the policy tests. Each one is
  removed when its test exits.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Returns a unique path under the system temp directory. Nothing is created."
  @spec tmp_path(String.t()) :: Path.t()
  def tmp_path(name \\ "vf_config") do
    Path.join(System.tmp_dir!(), "#{name}_#{System.unique_integer([:positive])}_#{System.os_time()}")
  end

  @doc """
  Creates a repository on `master` with one commit that holds `files`, a map of
  relative paths to contents. The repository is removed when the test exits.
  """
  @spec new(%{String.t() => String.t()}) :: Path.t()
  def new(files \\ %{}) do
    root = tmp_path()
    on_exit(fn -> File.rm_rf!(root) end)
    File.mkdir_p!(root)

    git!(root, ["init", "-q", "-b", "master"])
    git!(root, ["config", "user.name", "Test"])
    git!(root, ["config", "user.email", "test@example.com"])
    git!(root, ["config", "commit.gpgsign", "false"])
    write_files!(root, files)
    commit!(root, "init")
    root
  end

  @doc "Writes files into a repository, and commits them when they change the tree."
  @spec commit!(Path.t(), String.t(), %{String.t() => String.t()}) :: :ok
  def commit!(root, message, files \\ %{}) do
    write_files!(root, files)
    git!(root, ["add", "-A"])
    git!(root, ["commit", "-q", "--allow-empty", "-m", message])
    :ok
  end

  @doc "Creates a branch at HEAD, without switching to it."
  @spec branch!(Path.t(), String.t()) :: :ok
  def branch!(root, name) do
    git!(root, ["branch", name])
    :ok
  end

  @doc """
  Adds a linked worktree on `branch` in a new temporary directory, and returns its path.
  """
  @spec worktree!(Path.t(), String.t()) :: Path.t()
  def worktree!(root, branch) do
    path = tmp_path("vf_config_worktree")
    on_exit(fn -> File.rm_rf!(path) end)
    git!(root, ["worktree", "add", "-q", path, branch])
    path
  end

  @doc "Sets a value in the repository's local git config."
  @spec set_config!(Path.t(), String.t(), String.t()) :: :ok
  def set_config!(root, name, value) do
    git!(root, ["config", "--local", name, value])
    :ok
  end

  @doc "Writes a file into a repository, creating its directories."
  @spec write!(Path.t(), String.t(), String.t()) :: :ok
  def write!(root, relative, content) do
    path = Path.join(root, relative)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
    :ok
  end

  @doc "Writes a user file that holds `document`, and returns its path."
  @spec user_file!(map()) :: Path.t()
  def user_file!(document) do
    dir = tmp_path("vf_config_user")
    on_exit(fn -> File.rm_rf!(dir) end)
    File.mkdir_p!(dir)
    path = Path.join(dir, "vibeflow.json")
    File.write!(path, JSON.encode!(document))
    path
  end

  @doc "Returns a user file path that does not exist."
  @spec missing_user_file() :: Path.t()
  def missing_user_file, do: Path.join(tmp_path("vf_config_missing"), "vibeflow.json")

  @doc "Runs git in a repository and returns its output. Raises when git fails."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(root, args) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true) do
      {out, 0} -> out
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end

  defp write_files!(root, files) do
    for {relative, content} <- files, do: write!(root, relative, content)
    :ok
  end
end
