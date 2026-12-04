defmodule Vf.Main do
  @moduledoc """
  The `vf` command line and the escript entry point (ADR-E08).

  `run/3` is the pure seam: it takes the arguments, the working directory and the environment.
  `main/1` is the only function that halts the VM, so the tests call `run/3`.

  What `run/3` returns depends on the command:

    * `doctor`, `overview`, `shell-init`, `help`, `version`, and the usage errors return
      `{exit, stdout, stderr}`.
    * The pipeline commands `init`, `clone`, `start`, `status`, `log`, `delete`, `rename`, `promote`,
      `worktree`, `completion`, `add`, `unstage`, `git`, `debug event`, `flush`, `policy list`, `policy get` and
      `tag --check`, `integrate` and `publish` return the exit code alone. The pipeline prints its own output: the output of the
      action on standard output whenever the action ran, and the failures and the config warnings on
      standard error. A test captures them with `ExUnit.CaptureIO`. `main/1` adds nothing to that output.

  `doctor` is `Vf.CLI.Doctor`. `help` (also `--help` and `-h`) and `version` are answered here.
  `policy set`, `policy add` and `policy unset` are refused as not built yet, through `Vf.CLI.Policy`,
  without the pipeline. `vf tag` with anything other than `--check` is refused the same way, through
  `Vf.CLI.Tag.refuse/1`. `push` and `finish` are refused by design, as "not available yet" (ADR-E11), and
  they open no spool and touch no git. `vf git push` is refused the same way, before the pipeline, by
  `Vf.CLI.Git.refusal/1`. Every other command of ADR-E11 is a stub that exits 2 with "not
  available in this build" until its app is built, and `help` marks it "(not built yet)".

  `-h` or `--help` after a command name prints that command's usage (`@usages`) to standard output, with
  exit 0. It is answered before the command is dispatched, so nothing runs, no spool opens and nothing is
  recorded.
  """

  alias Vf.CLI.{Add, Completion, Doctor, Git, Overview, Policy, ShellInit, Tag, Unstage, Worktree}
  alias Vf.CLI.Debug.Event, as: DebugEvent
  alias Vf.Composite.{Rebase, Sync, Update}
  alias Vf.Delivery.Flush
  alias Vf.Flow.{Clone, Delete, Init, Integrate, Log, Promote, Rename, Start, Status}
  alias Vf.Release.Publish
  alias Vf.Spool
  alias Vf.Spool.PathEnv

  @usage "usage: vf <command> [arguments]\n"

  # A spool that cannot be opened exits 75, and the message names its path (C04 I4).
  @spool_failed 75

  @stubs ~w()

  # Refused by design, not stubs (ADR-E11): the refusal names them "not available yet".
  @refused ~w(push finish)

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
    "status" =>
      "show the branch model of the flow, with each branch's type, parent, base and worktree",
    "log" => "show the history of the flow",
    "sync" => "sync the long-running branches with their remote",
    "promote" => "promote a change to the next long-running branch",
    "delete" => "delete a topic branch and its worktree",
    "integrate" => "open and check the review request of a topic branch",
    "overview" => "show the base and topic branches, with their parents and worktrees",
    "publish" => "upload the dist/ files to the forge release of a tag",
    "rebase" => "rebase a topic branch onto its base",
    "rename" => "rename a topic branch",
    "update" => "update a topic branch from its base",
    "worktree" => "list the worktrees and the branch each has checked out",
    "debug" => "record a debug event, given as a JSON object",
    "flush" => "deliver the queued events to the delivery sinks",
    "shell-init" => "print a shell function that moves the shell into new worktrees",
    "completion" => "print the shell completion script",
    "policy" => "list and get the resolved policy (set, add and unset are not built yet)",
    "tag" => "check the release tags with --check (creating tags is not built yet)",
    "git" => "run git through vf",
    "push" => "push a branch",
    "finish" => "finish a topic branch"
  }

  @commands @descriptions |> Map.keys() |> Enum.sort()

  @help_flags ~w(-h --help)
  @policy_verbs ~w(list get set add unset)

  # The usage of each command, by the name `usage_name/1` gives it: a usage line, then one line of
  # purpose. `debug` answers for its one form, so `debug event` is the name. The stubs and the refused
  # commands are answered with their usage too, and their purpose line says they are not built.
  @stub_usages for name <- @stubs,
                   into: %{},
                   do: {name, "usage: vf #{name}\n  #{@descriptions[name]} (not built yet)\n"}

  @refused_usages for name <- @refused,
                      into: %{},
                      do:
                        {name,
                         "usage: vf #{name}\n  #{@descriptions[name]} (not available yet)\n"}

  @built_usages %{
    "rebase" =>
      "usage: vf rebase [--continue | --abort]\n  rebase a topic branch onto its base; a conflict exits 3, and --continue or --abort goes on or undoes it\n",
    "update" =>
      "usage: vf update [--continue | --abort]\n  update a topic branch from its base, or dev from master; a conflict exits 3, and --continue or --abort goes on or undoes it\n",
    "sync" =>
      "usage: vf sync [--continue | --abort]\n  fetch origin, bring master and dev up to it, and rebase the current topic; a conflict exits 3, and --continue or --abort goes on or undoes it\n",
    "doctor" =>
      "usage: vf doctor [--probe]\n  check the tools, the repository, the policy, the delivery and the forge\n",
    "help" => "usage: vf help\n  show the commands that vf has\n",
    "version" => "usage: vf version\n  show the version, and the Elixir and OTP versions\n",
    "overview" =>
      "usage: vf overview\n  show the base and topic branches, with their parents and worktrees\n",
    "shell-init" =>
      "usage: vf shell-init <bash|zsh|fish>\n  print a shell function that moves the shell into new worktrees\n",
    "init" => "usage: vf init [--namespace NAME]\n  set up the flow in this repository\n",
    "clone" =>
      "usage: vf clone URL DIR\n  clone a repository into DIR, and set up the flow in it\n",
    "start" =>
      "usage: vf start TOPIC [--carry]\n  start a topic branch and its worktree; --carry moves the uncommitted tracked changes into it\n",
    "add" => "usage: vf add <path>...\n  stage paths in the index\n",
    "unstage" => "usage: vf unstage <path>...\n  unstage paths, and keep their changes\n",
    "commit" =>
      "usage: vf commit [-m MESSAGE] [-y|--yes]\n  commit the staged changes, with a message from -m or from the commit-message agent; -y skips the review of an agent message\n",
    "status" =>
      "usage: vf status\n  show the branch model of the flow, with each branch's type, parent, base and worktree\n",
    "log" => "usage: vf log\n  show the commits that the topic has and its base does not\n",
    "tag" =>
      "usage: vf tag --check\n  check the release tags of the umbrella; creating tags is not built yet\n",
    "test" =>
      "usage: vf test\n  run the check and test recipes of the justfile, and report pass or fail for each\n",
    "promote" => "usage: vf promote\n  promote a change to the next long-running branch\n",
    "delete" =>
      "usage: vf delete TOPIC [-f]\n  delete a topic branch and its worktree; -f abandons it\n",
    "rename" =>
      "usage: vf rename TOPIC NEW-NAME\n  rename a topic branch and move its worktree\n",
    "worktree" =>
      "usage: vf worktree\n  list the worktrees and the branch each has checked out\n",
    "debug event" =>
      "usage: vf debug event --data <json-object>\n  record a debug event, given as a JSON object\n",
    "completion" => "usage: vf completion <bash|zsh|fish>\n  print the shell completion script\n",
    "policy" =>
      "usage: vf policy list | get <key>\n  list and get the resolved policy (set, add and unset are not built yet)\n",
    "policy list" => "usage: vf policy list\n  list the resolved policy\n",
    "policy get" => "usage: vf policy get <key>\n  get one value of the resolved policy\n",
    "policy set" => "usage: vf policy set <key> <value>\n  set a policy value (not built yet)\n",
    "policy add" => "usage: vf policy add <key> <value>\n  add a policy value (not built yet)\n",
    "policy unset" => "usage: vf policy unset <key>\n  unset a policy value (not built yet)\n",
    "git" =>
      "usage: vf git <args>...\n  run git through vf, and record the call; push is not available yet\n",
    "flush" =>
      "usage: vf flush [--background] [--retry-now]\n  deliver the queued events to the delivery sinks; --background is the kick's form, --retry-now clears the breakers\n",
    "integrate" =>
      "usage: vf integrate\n  open the review request of the topic branch on the forge, and read its approval; the local integration is not built yet\n",
    "publish" =>
      "usage: vf publish TAG\n  upload the files of dist/ to the forge release of TAG\n"
  }

  @usages Map.merge(@built_usages, Map.merge(@stub_usages, @refused_usages))

  @doc """
  Runs `vf` with the arguments `argv` in the directory `cwd` and the environment `env`.

  For a command that is not a pipeline command, it returns `{exit, stdout, stderr}`. The codes are
  those of `vf doctor`: 0 ok, 1 a failed check, 2 a usage error or a refusal, 127 a missing tool.
  For the pipeline commands it returns the exit code only (see the moduledoc). `-h` or `--help` after a
  command name returns that command's usage with exit 0, for every command, and runs nothing.
  """
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}) ::
          {0 | 1 | 2 | 127, String.t(), String.t()} | non_neg_integer()
  def run(argv, cwd, env) do
    case usage(argv) do
      {:ok, text} -> {0, text, ""}
      :error -> dispatch(argv, cwd, env)
    end
  end

  defp dispatch([], _cwd, _env), do: {2, "", help()}
  defp dispatch(["doctor" | args], cwd, env), do: Doctor.main(args, cwd, env)
  defp dispatch(["overview" | args], cwd, env), do: Overview.run(args, cwd, env)
  defp dispatch(["shell-init" | args], _cwd, _env), do: ShellInit.run(args)
  defp dispatch(["help" | _args], _cwd, _env), do: {0, help(), ""}
  defp dispatch(["--help" | _args], _cwd, _env), do: {0, help(), ""}
  defp dispatch(["-h" | _args], _cwd, _env), do: {0, help(), ""}
  defp dispatch(["version" | _args], _cwd, _env), do: {0, version(), ""}
  defp dispatch(["init" | _] = argv, cwd, env), do: run_pipeline(Init, argv, cwd, env)
  defp dispatch(["clone" | _] = argv, cwd, env), do: run_pipeline(Clone, argv, cwd, env)
  defp dispatch(["start" | _] = argv, cwd, env), do: run_pipeline(Start, argv, cwd, env)
  defp dispatch(["status" | _] = argv, cwd, env), do: run_pipeline(Status, argv, cwd, env)
  defp dispatch(["log" | _] = argv, cwd, env), do: run_pipeline(Log, argv, cwd, env)
  defp dispatch(["delete" | _] = argv, cwd, env), do: run_pipeline(Delete, argv, cwd, env)
  defp dispatch(["rename" | _] = argv, cwd, env), do: run_pipeline(Rename, argv, cwd, env)
  defp dispatch(["promote" | _] = argv, cwd, env), do: run_pipeline(Promote, argv, cwd, env)
  defp dispatch(["worktree" | _] = argv, cwd, env), do: run_pipeline(Worktree, argv, cwd, env)
  defp dispatch(["completion" | _] = argv, cwd, env), do: run_pipeline(Completion, argv, cwd, env)
  defp dispatch(["add" | _] = argv, cwd, env), do: run_pipeline(Add, argv, cwd, env)
  defp dispatch(["unstage" | _] = argv, cwd, env), do: run_pipeline(Unstage, argv, cwd, env)
  defp dispatch(["integrate" | _] = argv, cwd, env), do: run_pipeline(Integrate, argv, cwd, env)
  defp dispatch(["publish" | _] = argv, cwd, env), do: run_pipeline(Publish, argv, cwd, env)

  defp dispatch(["commit" | _] = argv, cwd, env),
    do: run_pipeline(Vf.Commit.Action, argv, cwd, env)

  defp dispatch(["git" | _] = argv, cwd, env) do
    case Git.refusal(argv) do
      nil -> run_pipeline(Git, argv, cwd, env)
      refusal -> {2, "", refusal}
    end
  end

  defp dispatch(["debug" | _] = argv, cwd, env), do: run_pipeline(DebugEvent, argv, cwd, env)
  defp dispatch(["flush" | _] = argv, cwd, env), do: run_pipeline(Flush, argv, cwd, env)
  defp dispatch(["rebase" | _] = argv, cwd, env), do: run_pipeline(Rebase, argv, cwd, env)
  defp dispatch(["update" | _] = argv, cwd, env), do: run_pipeline(Update, argv, cwd, env)
  defp dispatch(["sync" | _] = argv, cwd, env), do: run_pipeline(Sync, argv, cwd, env)

  defp dispatch(["policy", "list" | _] = argv, cwd, env),
    do: run_pipeline(Policy.List, argv, cwd, env)

  defp dispatch(["policy", "get" | _] = argv, cwd, env),
    do: run_pipeline(Policy.Get, argv, cwd, env)

  defp dispatch(["policy" | _] = argv, _cwd, _env), do: Policy.refuse(argv)

  defp dispatch(["tag", "--check"] = argv, cwd, env), do: run_pipeline(Tag, argv, cwd, env)
  defp dispatch(["tag" | _] = argv, _cwd, _env), do: Tag.refuse(argv)
  defp dispatch(["test" | _] = argv, cwd, env), do: run_pipeline(Vf.Quality.Test, argv, cwd, env)

  defp dispatch([command | _args], _cwd, _env) when command in @stubs,
    do: {2, "", "vf #{command}: not available in this build\n"}

  defp dispatch([command | _args], _cwd, _env) when command in @refused,
    do: {2, "", "vf #{command}: not available yet\n"}

  defp dispatch([command | _args], _cwd, _env),
    do: {2, "", "vf: unknown command #{command}\n" <> @usage}

  # coveralls-ignore-start
  @doc """
  The escript entry point. It starts the application, runs `run/3` with the current directory
  and environment, prints what it returned, and halts with the exit code.
  """
  @spec main([String.t()]) :: no_return()
  def main(argv) do
    {:ok, _started} = Application.ensure_all_started(:vf)
    System.halt(argv |> run(File.cwd!(), System.get_env()) |> emit())
  end

  defp emit({code, out, err}) do
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  defp emit(code), do: code

  # coveralls-ignore-stop

  @doc """
  Runs a pipeline action (`Vf.Pipeline.Action`) in the directory `cwd` with the environment `env`,
  and returns its exit code. This is the one place where a pipeline action meets the spool.

  A state-changing action (its mutation is not nil) opens the writable spool (ADR-E03). It builds the
  spool's path environment from `env`, runs the action with `run_action/3`, and closes the spool. A
  read-only action opens no spool and passes none, because it records nothing (D2). So it runs even
  when the state directory cannot be opened. The spool reads no environment (C04).

  A spool that cannot be opened exits 75. The message on standard error names the spool directory,
  and it names the cause. With no state directory in `env` (`VF_STATE_DIR`, `XDG_STATE_HOME` or
  `HOME`), there is no spool to name, so the message says which variables to set.

  The options are those of `run_action/3`. The interrupt flag is `:interrupt` (default
  `Vf.Interrupt`). Once the spool is open, a cleanup that closes it is registered with that flag, so
  a second interrupt releases the writer lock before it halts.
  """
  @spec run_pipeline(
          module(),
          [String.t(), ...],
          Path.t(),
          %{String.t() => String.t()},
          keyword()
        ) ::
          non_neg_integer()
  def run_pipeline(action, [name | _] = argv, cwd, env, opts \\ []) do
    opts = Keyword.merge([cwd: cwd, env: env], opts)

    if action.mutation() == nil do
      run_action(action, argv, opts)
    else
      run_writable(action, argv, name, env, opts)
    end
  end

  defp run_writable(action, argv, name, env, opts) do
    case open_spool(path_env(env)) do
      {:ok, handle} ->
        interrupt = Keyword.get(opts, :interrupt, Vf.Interrupt)
        cleanup = Vf.Interrupt.register_cleanup(interrupt, fn -> Spool.close(handle) end)

        try do
          # A recorded run kicks the background flush (C05). The kick reads VF_NO_FLUSH from this environment.
          opts = Keyword.put(opts, :spool, {Spool, handle})

          run_action(
            action,
            argv,
            Keyword.put_new(opts, :kick, fn -> Vf.Delivery.flush_kick(env) end)
          )
        after
          # A second interrupt runs the cleanup, which closes the spool, and then halts. Otherwise this
          # closes it, so the spool closes once either way.
          if Vf.Interrupt.unregister_cleanup(interrupt, cleanup), do: Spool.close(handle)
        end

      {:error, detail} ->
        IO.write(:stderr, "vf #{name}: #{detail}\n")
        @spool_failed
    end
  end

  @doc """
  Runs a pipeline action (`Vf.Pipeline.Action`) and returns its exit code. The entry supplies the
  real interrupt count, read from the interrupt flag `:interrupt` (default `Vf.Interrupt`). The
  caller supplies `:cwd`, `:env`, `:spool` and the other `Vf.Pipeline.run/3` options. Without a
  `:spool` a state-changing run is refused, so it exits 75. A read-only run writes nothing, so it
  needs no spool.

  The pipeline prints its own messages on standard error, so this returns the exit code. The
  commands reach it through `run_pipeline/4`, which opens the spool.
  """
  @spec run_action(module(), [String.t()], keyword()) :: non_neg_integer()
  def run_action(action, argv, opts) do
    {interrupt, opts} = Keyword.pop(opts, :interrupt, Vf.Interrupt)
    opts = Keyword.put(opts, :interrupts, fn -> Vf.Interrupt.count(interrupt) end)
    Vf.Pipeline.run(action, argv, opts)
  end

  defp path_env(env) do
    %PathEnv{
      vf_state_dir: setting(env, "VF_STATE_DIR"),
      xdg_state_home: setting(env, "XDG_STATE_HOME"),
      local_app_data: setting(env, "LOCALAPPDATA"),
      home: setting(env, "HOME")
    }
  end

  # An empty variable is unset, as an empty XDG_CONFIG_HOME is (Vf.Config.Files).
  defp setting(env, name) do
    case Map.get(env, name) do
      "" -> nil
      value -> value
    end
  end

  defp open_spool(path_env) do
    case PathEnv.fetch_state_dir(path_env, os()) do
      :error ->
        {:error, "no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME"}

      {:ok, _state} ->
        case Spool.open_spool(path_env) do
          {:ok, handle} ->
            {:ok, handle}

          {:error, reason} ->
            dir = Spool.spool_path(path_env)
            {:error, "cannot open the spool at #{dir}: #{describe_spool_error(reason)}"}
        end
    end
  end

  defp describe_spool_error({:unwritable, _dir, reason}), do: reason
  # The path is quoted for a POSIX shell, so a space or a quote in it is removed as named.
  defp describe_spool_error({:locked, lock}) do
    quoted = "'" <> String.replace(lock, "'", "'\\''") <> "'"

    "the writer lock #{lock} is held, so another vf run may be using the spool; " <>
      "once no vf run is active, remove that file by hand with: rm #{quoted}"
  end

  defp describe_spool_error({:newer, found, supported}),
    do: "written by a newer vf (schema #{found}, this vf supports #{supported})"

  # The OS picks between the XDG and the LOCALAPPDATA inputs, as Vf.Spool does.
  defp os, do: if(match?({:win32, _}, :os.type()), do: :windows, else: :unix)

  # The usage of a command, when `-h` or `--help` follows its name. An unknown name has no usage, so it
  # falls through to dispatch, which names it as unknown.
  defp usage([_command | args] = argv) do
    if Enum.any?(args, &(&1 in @help_flags)),
      do: Map.fetch(@usages, usage_name(argv)),
      else: :error
  end

  defp usage(_argv), do: :error

  defp usage_name(["policy", verb | _rest]) when verb in @policy_verbs, do: "policy " <> verb
  defp usage_name(["debug" | _rest]), do: "debug event"
  defp usage_name([command | _rest]), do: command

  defp help do
    width = @commands |> Enum.map(&String.length/1) |> Enum.max()

    lines =
      Enum.map(@commands, fn command ->
        "  " <> String.pad_trailing(command, width + 2) <> describe(command) <> "\n"
      end)

    @usage <> "\ncommands:\n" <> Enum.join(lines)
  end

  defp describe(command) when command in @stubs, do: @descriptions[command] <> " (not built yet)"

  defp describe(command) when command in @refused,
    do: @descriptions[command] <> " (not available yet)"

  defp describe(command), do: @descriptions[command]

  defp version do
    "vf #{Application.spec(:vf, :vsn)}\n" <>
      "elixir #{System.version()}\n" <>
      "otp #{:erlang.system_info(:otp_release)}\n"
  end
end
