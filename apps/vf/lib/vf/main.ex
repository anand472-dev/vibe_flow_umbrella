defmodule Vf.Main do
  @moduledoc """
  The `vf` command line and the escript entry point (ADR-E08).

  `run/3` is the pure seam: it takes the arguments, the working directory and the environment,
  and returns the exit code with stdout and stderr. `main/1` is the only function that halts
  the VM, so the tests call `run/3`.

  `doctor` is `Vf.CLI.Doctor`. `help` (also `--help` and `-h`) and `version` are answered here.
  Every other command of ADR-E11 is a stub that exits 2 with "not available in this build" until
  its app is built, and `help` marks it "(not built yet)".
  """

  alias Vf.CLI.{Doctor, Overview, ShellInit}

  @usage "usage: vf <command> [arguments]\n"

  @stubs ~w(init clone start add unstage commit test status log sync promote delete integrate
            publish rebase rename update worktree debug flush completion policy tag git push finish)

  @descriptions %{
    "doctor" => "check the tools, the repository, the policy, the delivery and the forge",
    "help" => "show this help",
    "version" => "show the version, and the Elixir and OTP versions",
    "init" => "set up the flow in this repository",
    "clone" => "clone a repository and set up the flow",
    "start" => "start a topic branch and its worktree",
    "add" => "stage changes",
    "unstage" => "unstage changes",
    "commit" => "commit the staged changes, with a message from an agent",
    "test" => "run the quality gates",
    "status" => "show the working tree and the state of the flow",
    "log" => "show the history of the flow",
    "sync" => "sync the long-running branches with their remote",
    "promote" => "promote a change to the next long-running branch",
    "delete" => "delete a topic branch and its worktree",
    "integrate" => "integrate a topic branch into its target",
    "overview" => "show the base and topic branches, with their parents and worktrees",
    "publish" => "publish a release",
    "rebase" => "rebase a topic branch onto its base",
    "rename" => "rename a topic branch",
    "update" => "update a topic branch from its base",
    "worktree" => "manage worktrees",
    "debug" => "show diagnostic information",
    "flush" => "deliver the queued heartbeats",
    "shell-init" => "print a shell function that moves the shell into new worktrees",
    "completion" => "print the shell completion script",
    "policy" => "show the resolved policy",
    "tag" => "tag a release",
    "git" => "run git through vf",
    "push" => "push a branch",
    "finish" => "finish a topic branch"
  }

  @commands @descriptions |> Map.keys() |> Enum.sort()

  @doc """
  Runs `vf` with the arguments `argv` in the directory `cwd` and the environment `env`.
  Returns the exit code, stdout and stderr. The codes are those of `vf doctor`: 0 ok, 1 a failed
  check, 2 a usage error or a refusal, 127 a missing tool.
  """
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}) ::
          {0 | 1 | 2 | 127, String.t(), String.t()}
  def run([], _cwd, _env), do: {2, "", help()}
  def run(["doctor" | args], cwd, env), do: Doctor.main(args, cwd, env)
  def run(["overview" | args], cwd, env), do: Overview.run(args, cwd, env)
  def run(["shell-init" | args], _cwd, _env), do: ShellInit.run(args)
  def run(["help" | _args], _cwd, _env), do: {0, help(), ""}
  def run(["--help" | _args], _cwd, _env), do: {0, help(), ""}
  def run(["-h" | _args], _cwd, _env), do: {0, help(), ""}
  def run(["version" | _args], _cwd, _env), do: {0, version(), ""}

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

  @doc """
  Runs a pipeline action (`Vf.Pipeline.Action`) and returns its exit code. The entry supplies the
  real interrupt count, read from the interrupt flag `:interrupt` (default `Vf.Interrupt`). The
  caller supplies `:cwd`, `:env`, `:spool` and the other `Vf.Pipeline.run/3` options. Without a
  `:spool` a record is refused, so the run exits 75.

  The pipeline prints its own messages on standard error, so this returns the exit code, not the
  `run/3` triple. No command is routed here yet.
  """
  @spec run_action(module(), [String.t()], keyword()) :: non_neg_integer()
  def run_action(action, argv, opts) do
    {interrupt, opts} = Keyword.pop(opts, :interrupt, Vf.Interrupt)
    opts = Keyword.put(opts, :interrupts, fn -> Vf.Interrupt.count(interrupt) end)
    Vf.Pipeline.run(action, argv, opts)
  end

  defp help do
    width = @commands |> Enum.map(&String.length/1) |> Enum.max()

    lines =
      Enum.map(@commands, fn command ->
        "  " <> String.pad_trailing(command, width + 2) <> describe(command) <> "\n"
      end)

    @usage <> "\ncommands:\n" <> Enum.join(lines)
  end

  defp describe(command) when command in @stubs, do: @descriptions[command] <> " (not built yet)"
  defp describe(command), do: @descriptions[command]

  defp version do
    "vf #{Application.spec(:vf, :vsn)}\n" <>
      "elixir #{System.version()}\n" <>
      "otp #{:erlang.system_info(:otp_release)}\n"
  end
end
