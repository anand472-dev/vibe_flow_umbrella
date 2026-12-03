defmodule Vf.CLI.TestSupport do
  @moduledoc """
  The helpers of the doctor tests: temporary repositories, a PATH directory of fake tools, the
  environment a doctor run is given, and the user file it reads. Everything is removed when the
  test exits.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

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
    git!(root, ["-c", "user.name=vf", "-c", "user.email=vf@example.invalid", "commit", "-q", "--no-gpg-sign", "--allow-empty", "-m", "init"])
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
end
