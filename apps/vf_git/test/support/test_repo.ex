defmodule Vf.Git.TestRepo do
  @moduledoc "Temporary git repositories for the wrapper tests, removed when each test exits."

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Git.Backend

  @doc "Creates an empty repository on `master`, with no commit and no index, and returns its path."
  @spec init() :: Path.t()
  def init do
    root = tmp_path("vf_git_repo")
    on_exit(fn -> File.rm_rf!(root) end)
    File.mkdir_p!(root)

    git!(root, ["init", "-q", "-b", "master"])
    git!(root, ["config", "user.name", "Test"])
    git!(root, ["config", "user.email", "test@example.com"])
    git!(root, ["config", "commit.gpgsign", "false"])
    root
  end

  @doc """
  Creates a repository on `master` with one commit, and returns its path. `env` is given to
  that commit, so a test can date it (for example with `GIT_COMMITTER_DATE`).
  """
  @spec new([{String.t(), String.t()}]) :: Path.t()
  def new(env \\ []) do
    root = init()
    write!(root, "README.md", "hello\n")
    git!(root, ["add", "-A"])
    git!(root, ["commit", "-q", "-m", "init"], env)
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

  @doc "Runs git in a repository, with the given environment pairs, and returns its output. Raises when git fails."
  @spec git!(Path.t(), [String.t()], [{String.t(), String.t()}]) :: String.t()
  def git!(root, args, env \\ []) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true, env: env) do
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

  @doc "Returns the backend handle of a repository path, with no environment."
  @spec handle(Path.t()) :: Backend.handle()
  def handle(path), do: Backend.handle(path)

  @doc "Returns the commit id that a revision names. Raises when git fails."
  @spec oid!(Path.t(), String.t()) :: String.t()
  def oid!(root, revision), do: root |> git!(["rev-parse", revision]) |> String.trim()

  @doc "Creates an empty commit with `message`, and returns its commit id."
  @spec commit!(Path.t(), String.t()) :: String.t()
  def commit!(root, message) do
    git!(root, ["commit", "-q", "--allow-empty", "-m", message])
    oid!(root, "HEAD")
  end

  @doc "Returns a directory that is not inside a repository. It is removed when the test exits."
  @spec not_a_repo!() :: Path.t()
  def not_a_repo! do
    dir = tmp_path("vf_git_not_repo")
    on_exit(fn -> File.rm_rf!(dir) end)
    File.mkdir_p!(dir)
    dir
  end

  @doc "Returns a path for a scratch index file. Nothing is created, and the file is removed when the test exits."
  @spec scratch_path() :: Path.t()
  def scratch_path do
    path = tmp_path("vf_git_scratch")
    on_exit(fn -> File.rm_rf!(path) end)
    path
  end

  @doc "Returns the path with its symbolic links resolved, as `pwd -P` prints it."
  @spec canonical(Path.t()) :: Path.t()
  def canonical(path) do
    {out, 0} = System.cmd("/bin/sh", ["-c", "pwd -P"], cd: path)
    String.trim(out)
  end
end
