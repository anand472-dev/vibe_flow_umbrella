defmodule Vf.TestRepo do
  @moduledoc """
  A template repository for tests. git builds it once per test run: a repository on `main`, with
  one commit and a fixed identity in its own config. `copy/1` makes an independent copy at a new
  path, so a test gets its own repository without running git to build one.

  The module uses only the standard library and the git CLI, so every app's tests can use it.
  """

  @key {__MODULE__, :template}
  @lock {__MODULE__, :build}

  @doc "Returns the path of the template, building it on first use."
  @spec template() :: Path.t()
  def template do
    case :persistent_term.get(@key, nil) do
      nil -> :global.trans({@lock, self()}, &build_once/0)
      path -> path
    end
  end

  @doc "Copies the template to `dest`, which must not exist, and returns `dest`."
  @spec copy(Path.t()) :: Path.t()
  def copy(dest) do
    if File.exists?(dest), do: raise(ArgumentError, "#{dest} already exists")

    File.mkdir_p!(Path.dirname(dest))
    File.cp_r!(template(), dest)
    dest
  end

  @doc "Forgets the template, so the next call builds a new one. For tests of the build."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase(@key)
    :ok
  end

  # Builds the template once. A caller that waited for the lock finds the template already built.
  defp build_once do
    case :persistent_term.get(@key, nil) do
      nil ->
        path = make()
        :persistent_term.put(@key, path)
        path

      path ->
        path
    end
  end

  defp make do
    dir =
      Path.join(
        System.tmp_dir!(),
        "vf_template_#{System.unique_integer([:positive])}_#{System.os_time()}"
      )

    File.mkdir_p!(dir)
    git!(dir, ["init", "-q", "-b", "main"])
    git!(dir, ["config", "--local", "user.name", "vf test"])
    git!(dir, ["config", "--local", "user.email", "test@vf.invalid"])
    git!(dir, ["config", "--local", "commit.gpgsign", "false"])
    File.write!(Path.join(dir, "README.md"), "hello\n")
    git!(dir, ["add", "README.md"])
    git!(dir, ["commit", "-q", "-m", "init"])
    dir
  end

  @doc """
  Runs git in `dir` and returns its output, trimmed. Raises when git fails. Tests use it for
  fixtures that the wrapper cannot build, such as commits from the working tree.
  """
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(dir, args) do
    case System.cmd("git", args, cd: dir, stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end
end
