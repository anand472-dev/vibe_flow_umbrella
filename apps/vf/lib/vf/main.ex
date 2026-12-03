defmodule Vf.Main do
  @moduledoc """
  The `vf` command line and the escript entry point (ADR-E08).

  `run/3` is the pure seam: it takes the arguments, the working directory and the environment,
  and returns the exit code with stdout and stderr. `main/1` is the only function that halts
  the VM, so the tests call `run/3`.

  `doctor` is `Vf.CLI.Doctor`. `help` and `version` are answered here. Every other command of
  ADR-E11 is a stub that exits 2 with "not available in this build" until its app is built.
  """

  alias Vf.CLI.Doctor

  @usage "usage: vf <command> [arguments]\n"

  @stubs ~w(init clone start add unstage commit test status log sync promote delete integrate
            overview publish rebase rename update worktree debug flush shell-init completion
            policy tag git push finish)

  @commands Enum.sort(["doctor", "help", "version" | @stubs])

  @doc """
  Runs `vf` with the arguments `argv` in the directory `cwd` and the environment `env`.
  Returns the exit code, stdout and stderr. The codes are those of `vf doctor`: 0 ok, 1 a failed
  check, 2 a usage error or a refusal, 127 a missing tool.
  """
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}) ::
          {0 | 1 | 2 | 127, String.t(), String.t()}
  def run([], _cwd, _env), do: {2, "", help()}
  def run(["doctor" | args], cwd, env), do: Doctor.main(args, cwd, env)
  def run(["help" | _args], _cwd, _env), do: {0, help(), ""}
  def run(["version" | _args], _cwd, _env), do: {0, "vf #{Application.spec(:vf, :vsn)}\n", ""}

  def run([command | _args], _cwd, _env) when command in @stubs,
    do: {2, "", "vf #{command}: not available in this build\n"}

  def run([command | _args], _cwd, _env), do: {2, "", "vf: unknown command #{command}\n" <> @usage}

  # coveralls-ignore-start
  @doc """
  The escript entry point. It starts the application, runs `run/3` with the current directory
  and environment, prints stdout and stderr, and halts with the exit code.
  """
  @spec main([String.t()]) :: no_return()
  def main(argv) do
    {:ok, _started} = Application.ensure_all_started(:vf)
    {code, out, err} = run(argv, File.cwd!(), System.get_env())
    IO.write(out)
    IO.write(:stderr, err)
    System.halt(code)
  end

  # coveralls-ignore-stop

  defp help do
    @usage <> "\ncommands:\n" <> Enum.map_join(@commands, &"  #{&1}\n")
  end
end
