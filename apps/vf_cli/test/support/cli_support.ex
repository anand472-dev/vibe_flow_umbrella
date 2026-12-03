defmodule Vf.CLI.TestSupport do
  @moduledoc """
  The helpers of the doctor tests: temporary repositories, a PATH directory of fake tools, the
  environment a doctor run is given, and the user file it reads. Everything is removed when the
  test exits.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.CLI.TestSpool
  alias Vf.Git.Wrapper
  alias Vf.Pipeline
  alias Vf.Pipeline.{Cx, Repo}

  @doc "Returns a fresh temporary directory, removed when the test exits."
  @spec tmp(String.t()) :: Path.t()
  def tmp(name) do
    dir = Path.join(System.tmp_dir!(), "vf_cli_#{name}_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    # git reports the resolved path, so the tests compare with it (/var is /private/var on macOS).
    {real, 0} = System.cmd("pwd", ["-P"], cd: dir)
    String.trim(real)
  end

  @doc "Creates a repository, with `remote.origin.url` set to `origin` when one is given."
  @spec repo(String.t() | nil) :: Path.t()
  def repo(origin \\ nil) do
    root = tmp("repo")
    git!(root, ["init", "-q", "-b", "master"])
    # A repository with no commit has no HEAD, and the policy reads HEAD (vf_config §4).
    git!(root, [
      "-c",
      "user.name=vf",
      "-c",
      "user.email=vf@example.invalid",
      "commit",
      "-q",
      "--no-gpg-sign",
      "--allow-empty",
      "-m",
      "init"
    ])

    if origin, do: git!(root, ["config", "remote.origin.url", origin])
    root
  end

  @doc "Sets a key in a repository's local git config."
  @spec set_config!(Path.t(), String.t(), String.t()) :: :ok
  def set_config!(root, key, value) do
    git!(root, ["config", "--local", key, value])
    :ok
  end

  @doc "Writes a file into a directory, creating its parents."
  @spec write!(Path.t(), String.t(), String.t()) :: :ok
  def write!(dir, relative, content) do
    path = Path.join(dir, relative)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
    :ok
  end

  @doc """
  Creates a directory of executables for a PATH. Each entry is a program name and the output of
  its `--version`, or `:git`, which links the real git into the directory.
  """
  @spec bin(%{String.t() => String.t() | :git}) :: Path.t()
  def bin(programs) do
    dir = tmp("bin")

    for {name, output} <- programs do
      path = Path.join(dir, name)

      case output do
        :git ->
          File.ln_s!(System.find_executable("git"), path)

        text ->
          File.write!(path, "#!/bin/sh\necho \"#{text}\"\n")
          File.chmod!(path, 0o755)
      end
    end

    dir
  end

  @doc """
  The environment of a doctor run: PATH is `bin_dir`, HOME and XDG_CONFIG_HOME are fresh
  directories, and the user file is `user_document` when one is given.
  """
  @spec env(Path.t(), map() | nil) :: %{String.t() => String.t()}
  def env(bin_dir, user_document \\ nil) do
    xdg = tmp("xdg")
    if user_document, do: write!(xdg, "vibeflow.json", JSON.encode!(user_document))

    %{"PATH" => bin_dir, "HOME" => tmp("home"), "XDG_CONFIG_HOME" => xdg}
  end

  @doc "The path of the user file that `env/2` configures."
  @spec user_file(%{String.t() => String.t()}) :: Path.t()
  def user_file(env), do: Path.join(env["XDG_CONFIG_HOME"], "vibeflow.json")

  @doc "Runs git in a directory and returns its output. Raises when git fails."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(root, args) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true) do
      {out, 0} -> out
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end

  @doc """
  Runs a pipeline action on `argv` in `cwd`, with the environment `env`, through `Vf.Pipeline.run/3`
  and an in-memory spool. Returns the exit code, the standard output and the standard error.
  """
  @spec run_action(module(), [String.t()], Path.t(), %{String.t() => String.t()}) ::
          {non_neg_integer(), String.t(), String.t()}
  def run_action(action, argv, cwd, env) do
    opts = [cwd: cwd, env: env, spool: {TestSpool, TestSpool.handle()}]

    {{code, out}, err} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        ExUnit.CaptureIO.with_io(fn -> Pipeline.run(action, argv, opts) end)
      end)

    {code, out, err}
  end

  @doc """
  Calls `act/1` of an action on a context for `argv` in the repository at `root`, read through
  `backend`. Returns the outcome and the standard output the run would print, or the error. It is for
  the failures that a run cannot reach, such as a backend that fails one call.
  """
  @spec act_of(module(), [String.t()], Path.t(), %{String.t() => String.t()}, module()) ::
          {term(), String.t()} | {:error, term()}
  def act_of(action, argv, root, env, backend \\ Wrapper) do
    cx = %Cx{argv: argv, repo: Repo.new(root, env, backend)}

    case action.act(cx) do
      {:ok, outcome, cx} -> {outcome, IO.iodata_to_binary(cx.output)}
      {:error, error} -> {:error, error}
    end
  end
end
