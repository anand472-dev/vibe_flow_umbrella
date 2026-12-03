defmodule Vf.Git.Raw do
  @moduledoc """
  Runs git for the planned callbacks that the vendored library has no function for. Git is
  started by `Vf.Exec` through `/bin/sh`, so the PATH of the handle finds it (DR-I4). The
  arguments are passed as positional parameters, so the shell does not parse them.

  `Vf.Exec` merges the standard error of a process into its output. `run/2` writes the
  standard error to a temporary file instead, so that it returns the two streams apart.
  """

  alias Vf.Git.Backend

  @timeout 30_000
  @capture_script ~S(git "$@")
  @run_script ~S(git "$@" 2>"$VF_STDERR")

  @doc """
  Runs git and returns `{:ok, {output, code}}`, as `Vf.Exec.run/3` does. The output holds
  what git printed on both streams. A non-zero code is still `{:ok, _}`.
  """
  @spec capture(Backend.handle(), [String.t()]) :: {:ok, {String.t(), non_neg_integer()}} | {:error, term()}
  def capture(handle, args), do: exec(handle, ["-c", @capture_script, "git" | args], [])

  @doc """
  Runs git and returns its exit status, its standard output and its standard error, apart.
  A non-zero status is still `{:ok, _}`. `{:error, reason}` means that git did not finish.
  `env` adds environment pairs to the git process.
  """
  @spec run(Backend.handle(), [String.t()], [{String.t(), String.t()}]) :: {:ok, Backend.output()} | {:error, term()}
  def run(handle, args, env \\ []) do
    stderr_path = temp_path()
    result = exec(handle, ["-c", @run_script, "git" | args], [{"VF_STDERR", stderr_path} | env])
    stderr = read_and_remove(stderr_path)

    with {:ok, {stdout, status}} <- result do
      {:ok, %{status: status, stdout: stdout, stderr: stderr}}
    end
  end

  @doc "Returns the PATH pair of a handle's environment for `Vf.Exec`, or nothing when the handle has no PATH."
  @spec path_env(Backend.handle()) :: [{String.t(), String.t()}]
  def path_env(%{env: %{"PATH" => path}}), do: [{"PATH", path}]
  def path_env(_handle), do: []

  # `Vf.Exec` does not fail when the directory is missing: the child exits with status 2 instead.
  # So the directory is checked here, and a missing one is a spawn error.
  defp exec(handle, script_args, env) do
    if File.dir?(handle.path) do
      Vf.Exec.run("/bin/sh", script_args, cd: handle.path, env: env ++ path_env(handle), timeout: @timeout)
    else
      {:error, {:spawn, "cannot change to #{handle.path}"}}
    end
  end

  defp temp_path do
    Path.join(System.tmp_dir!(), "vf_git_stderr_#{Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)}_#{System.os_time()}")
  end

  defp read_and_remove(path) do
    stderr =
      case File.read(path) do
        {:ok, content} -> content
        {:error, _reason} -> ""
      end

    _removed = File.rm(path)
    stderr
  end
end
