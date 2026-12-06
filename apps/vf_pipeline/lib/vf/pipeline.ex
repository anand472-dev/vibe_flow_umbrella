defmodule Vf.Pipeline do
  @moduledoc """
  The one entry point of a command run (C06). A run resolves the repository the action needs,
  preflights, runs the reconcile slot, acts, records, and kicks the flush, in that order. It returns
  the exit code (NFR-E6). It prints the output the action added with `Vf.Pipeline.Cx.say/2` on
  standard output whenever `act` ran, whatever the exit code, and the message of a failure on
  standard error.

  The event id is minted before `act` (I2), and the command event carries it, so the reflog message
  (`Vf.Pipeline.Reflog`) names the event that recorded the change. A state-changing action records one
  batch frame: the trace, the kind events it emitted, the `waka` events, and the `command` event last
  (I1). A read-only action records nothing.

  A run that is interrupted before `act` records nothing and exits 130 (PL-3). A first interrupt
  during `act` records an `interrupted` command event and exits 130 (PL-4). A second exits 130 at
  once, with nothing recorded (PL-5). A record that fails after `act` exits 75 and names the lost
  record, and the change that `act` made stays (I4).

  The run reaches the outside world only through the options of `run/3`, so the entry app supplies
  the real parts and the tests supply fakes:

    * `:spool`: `{module, handle}`, a `Vf.Pipeline.Spool` and its open handle. Without it a record fails,
      unless the run writes nothing (a read-only action).
    * `:interrupts`: a function that returns how many interrupts the run has received. Zero is none,
      one is the first, and two or more is a second. No entry supplies it in this build, so the
      default of zero applies to every run.
    * `:kick`: the flush kick (C05). It is called once after a successful record. Default: nothing.
    * `:reconcile`: the reconcile slot (C10), `cx -> :ok | {:error, error}`. Default: `:ok`.
    * `:waka`: the waka builder (C20), `(command_envelope, policy) -> [Vf.Schema.Kinds.Waka.t()]`. It is
      called only when `waka.enabled` is true. Default: no heartbeats.
    * `:policy`: the resolved policy. Default: loaded for the repository (`Vf.Config.load/3`).
    * `:warnings`: the config load warnings of a policy the caller passes. Each one is printed on
      stderr as a `WARN` line before the action runs. The exit code does not change. Default: none.
      A run that loads its own policy (`:policy` is nil) prints the warnings of that load the same way,
      and it ignores `:warnings`, so each warning is printed once.
    * `:cwd` and `:env`: the directory and the environment. Defaults: the current directory and the
      process environment.
    * `:actor`: the `Vf.Schema.Actor` of the run. Default: unknown.
    * `:machine` and `:vf_version`: the machine id and the vf version written on each envelope.
  """

  alias Vf.Config
  alias Vf.Git
  alias Vf.Pipeline.{Cx, Record, Repo, Sanitise, Trace}
  alias Vf.Schema
  alias Vf.Schema.{Actor, UUID}

  @usage 2
  @interrupted 130
  @record_failed 75

  @doc """
  Runs `action` with the arguments `argv`, the words after `vf` with the command name first, and
  returns the exit code. The options are the seams described in the module documentation.
  """
  @spec run(module(), [String.t()], keyword()) :: non_neg_integer()
  def run(action, argv, opts \\ []) do
    settings = settings(opts)
    Enum.each(caller_warnings(settings, opts), &warn/1)
    {code, message, output} = attempt(action, argv, settings, Trace.start(action.name(), argv))
    IO.write(:stderr, message)
    IO.write(output)
    code
  end

  # The warnings of a policy the caller passes. A run that loads its own policy prints the warnings
  # of that load in `policy/3`, so the caller's warnings are not printed twice.
  defp caller_warnings(%{policy: nil}, _opts), do: []
  defp caller_warnings(_settings, opts), do: Keyword.get(opts, :warnings, [])

  @doc """
  Returns `argv` made safe to record: the secret values are redacted, the URL userinfo is stripped,
  and the paths are replaced when `send_file_paths` is `"none"` (PL-6 to PL-8, I5).
  """
  @spec sanitise([String.t()], String.t()) :: [String.t()]
  def sanitise(argv, send_file_paths \\ "relative"), do: Sanitise.sanitise(argv, send_file_paths)

  defp settings(opts) do
    %{
      env: Keyword.get_lazy(opts, :env, &System.get_env/0),
      cwd: Keyword.get_lazy(opts, :cwd, &File.cwd!/0),
      policy: Keyword.get(opts, :policy),
      actor: Keyword.get(opts, :actor, %Actor{kind: :unknown}),
      machine: Keyword.get_lazy(opts, :machine, &machine/0),
      vf_version: Keyword.get_lazy(opts, :vf_version, &vf_version/0),
      interrupts: Keyword.get(opts, :interrupts, fn -> 0 end),
      spool: Keyword.get(opts, :spool),
      kick: Keyword.get(opts, :kick, fn -> :ok end),
      reconcile: Keyword.get(opts, :reconcile, fn _cx -> :ok end),
      waka: Keyword.get(opts, :waka, fn _command, _policy -> [] end)
    }
  end

  defp machine do
    {:ok, host} = :inet.gethostname()
    Schema.machine_id("", List.to_string(host))
  end

  defp vf_version, do: to_string(Application.spec(:vf_pipeline, :vsn))

  defp attempt(action, argv, settings, trace) do
    with {:ok, cx} <- resolve(action, argv, settings),
         {:ok, cx} <- preflight(action, cx),
         :ok <- reconcile(action, cx, settings),
         :ok <- before_act(settings) do
      act(action, argv, settings, trace, cx)
    else
      {:stop, code, message} -> {code, message, []}
    end
  end

  # Step 1: the repository the action needs, and the policy of that repository.
  defp resolve(action, argv, settings) do
    name = action.name()
    needs = action.needs()
    root = if needs == :no_repo, do: nil, else: Repo.discover(settings.cwd, settings.env)

    with :ok <- require_repo(needs, root, name),
         {:ok, policy} <- policy(settings, root, name) do
      repo = if root, do: Repo.new(root, settings.env, Git.impl(Config.git_backend(policy, name)))

      cx = %Cx{
        event_id: UUID.v7(),
        repo: repo,
        policy: policy,
        actor: settings.actor,
        env: settings.env,
        cwd: settings.cwd,
        argv: argv
      }

      {:ok, cx}
    end
  end

  defp require_repo(:repo, nil, name),
    do: {:stop, @usage, "vf #{name}: not in a git repository\n"}

  defp require_repo(_needs, _root, _name), do: :ok

  defp policy(%{policy: nil, env: env}, root, name) do
    case Config.load(root, Config.user_file(env), env) do
      {:ok, loaded} ->
        Enum.each(loaded.warnings, &warn/1)
        {:ok, loaded.policy}

      {:error, reason} ->
        {:stop, @usage, "vf #{name}: policy: #{inspect(reason)}\n"}
    end
  end

  defp policy(%{policy: policy}, _root, _name), do: {:ok, policy}

  defp warn(message), do: IO.write(:stderr, "WARN #{message}\n")

  # Step 2: the action's own preflight. A refusal stops the run before any change, so nothing is recorded.
  defp preflight(action, cx) do
    case action.preflight(cx) do
      {:error, error} -> refusal(action.name(), error)
      ok -> ok
    end
  end

  # Step 3: the reconcile slot. Its default does nothing until C10 supplies it.
  defp reconcile(action, cx, settings) do
    case settings.reconcile.(cx) do
      {:error, error} -> refusal(action.name(), error)
      _ok -> :ok
    end
  end

  # An interrupt before act records nothing (PL-3), and so does a second one (PL-5).
  defp before_act(settings) do
    if settings.interrupts.() == 0, do: :ok, else: {:stop, @interrupted, ""}
  end

  # Step 4: act, then the interrupts that arrived while it ran.
  defp act(action, argv, settings, trace, cx) do
    {cx, outcome} =
      case action.act(cx) do
        {:ok, outcome, cx} -> {cx, classify(outcome)}
        {:error, error} -> {cx, classify_error(action.name(), error)}
      end

    case settings.interrupts.() do
      0 -> record(action, argv, settings, trace, cx, outcome)
      1 -> record(action, argv, settings, trace, cx, {:interrupted, @interrupted, ""})
      _more -> {@interrupted, "", cx.output}
    end
  end

  # Step 5 and 6: record the run, then kick the flush once the batch is written.
  defp record(action, argv, settings, trace, cx, {result, code, message}) do
    name = action.name()

    run = %{
      name: name,
      mutation: action.mutation(),
      argv: argv,
      event_id: cx.event_id,
      repo: cx.repo,
      policy: cx.policy,
      actor: cx.actor,
      machine: settings.machine,
      vf_version: settings.vf_version,
      result: result,
      code: code,
      trace: Trace.finish(trace, code, settings.vf_version),
      emitted: cx.emitted,
      waka: settings.waka
    }

    case Record.write(run, settings.spool) do
      :skipped ->
        {code, message, cx.output}

      :ok ->
        settings.kick.()
        {code, message, cx.output}

      {:error, reason} ->
        {@record_failed, lost(name, cx.event_id, reason), cx.output}
    end
  end

  defp lost(name, event_id, reason) do
    "vf #{name}: the work happened, but it was not recorded: event #{event_id} is lost (#{inspect(reason)})\n"
  end

  defp classify(:pass), do: {:pass, 0, ""}
  defp classify({:override, _rule}), do: {:override, 0, ""}
  defp classify({:blocked, _rule}), do: {:blocked, 1, ""}
  defp classify(:stopped), do: {:stopped, 3, ""}
  defp classify(:aborted), do: {:aborted, @usage, ""}
  defp classify({:error, _step}), do: {:error, 1, ""}

  defp classify_error(name, {tag, message}) do
    {:error, exit_code(tag), "vf #{name}: #{message}\n"}
  end

  defp refusal(name, {tag, message}) do
    {:stop, exit_code(tag), "vf #{name}: #{message}\n"}
  end

  # A missing tool is 127, the only missing-dependency exit (C14). Every other refusal is a usage error.
  defp exit_code(:missing_tool), do: 127
  defp exit_code(_tag), do: @usage
end
