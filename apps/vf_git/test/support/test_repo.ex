defmodule Vf.Git.TestRepo do
  @moduledoc "Temporary git repositories for the wrapper tests, removed when each test exits."

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Creates a repository on `master` with one commit, and returns its path."
  @spec new() :: Path.t()
  def new do
    root = tmp_path("vf_git_repo")
    on_exit(fn -> File.rm_rf!(root) end)
    File.mkdir_p!(root)

    git!(root, ["init", "-q", "-b", "master"])
    git!(root, ["config", "user.name", "Test"])
    git!(root, ["config", "user.email", "test@example.com"])
    git!(root, ["config", "commit.gpgsign", "false"])
    write!(root, "README.md", "hello\n")
    git!(root, ["add", "-A"])
    git!(root, ["commit", "-q", "-m", "init"])
    root
  end

  @doc "Adds a linked worktree on `branch`, in a new temporary directory."
  @spec worktree!(Path.t(), String.t()) :: Path.t()
  def worktree!(root, branch) do
    path = tmp_path("vf_git_worktree")
    on_exit(fn -> File.rm_rf!(path) end)
    git!(root, ["worktree", "add", "-q", path, branch])
    path
  end

  @doc "Runs git in a repository and returns its output. Raises when git fails."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(root, args) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true) do
      {out, 0} -> out
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end

  @doc "Writes a file into a repository, creating its directories."
  @spec write!(Path.t(), String.t(), String.t()) :: :ok
  def write!(root, relative, content) do
    path = Path.join(root, relative)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
  end

  @doc "Returns a path under the system temp directory. Nothing is created."
  @spec tmp_path(String.t()) :: Path.t()
  def tmp_path(name) do
    Path.join(System.tmp_dir!(), "#{name}_#{System.unique_integer([:positive])}_#{System.os_time()}")
  end
end
