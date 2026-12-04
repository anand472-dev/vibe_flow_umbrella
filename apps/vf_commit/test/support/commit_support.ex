defmodule Vf.Commit.Support do
  @moduledoc """
  Test support for the commit action (test-only). A repository is a copy of the template repository,
  in a scratch directory of its own, with a `just` that answers the gate's recipes. The context of a run
  is built with the policy that `Vf.Config.load/3` resolves, so every key has its default.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Commit.Agent.Fake
  alias Vf.Config
  alias Vf.Git.Backend, as: GitBackend
  alias Vf.Git.Wrapper
  alias Vf.Ledger
  alias Vf.Pipeline.{Cx, Repo}
  alias Vf.Schema.{Actor, UUID}
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  @doc "A scratch directory, removed when the test ends."
  @spec scratch(String.t()) :: Path.t()
  def scratch(name) do
    dir = Tmp.dir(name)
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  @doc """
  A repository with one staged file, the gate's justfile, and the environment of a run. `codes` maps
  the two gate recipes to their exit codes. The environment has a `just` on its PATH, and a config
  directory of its own, so no test reads the real user config.
  """
  @spec repo(String.t(), %{String.t() => non_neg_integer()}) :: {Path.t(), map()}
  def repo(name, codes \\ %{"vf-check" => 0, "vf-test" => 0}) do
    scratch = scratch(name)
    root = TestRepo.copy(Path.join(scratch, "repo"))
    bin = Path.join(scratch, "bin")
    fake_just!(bin, codes)
    File.write!(Path.join(root, "justfile"), "vf-check:\n    true\n")

    env = %{
      "PATH" => bin <> ":" <> System.get_env("PATH", ""),
      "XDG_CONFIG_HOME" => Path.join(scratch, "config")
    }

    {root, env}
  end

  @doc "Stages `content` at `path` in the repository at `root`, the way `vf add` does."
  @spec stage!(Path.t(), String.t(), String.t()) :: :ok
  def stage!(root, path, content) do
    full = Path.join(root, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, content)
    TestRepo.git!(root, ["add", path])
    :ok
  end

  @doc "Writes the user config `document` to the path the environment gives it, as the loader reads it."
  @spec user_config!(map(), map()) :: :ok
  def user_config!(env, document) do
    path = Config.user_file(env)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, JSON.encode!(document))
    :ok
  end

  @doc """
  Sets the namespace of the repository at `root` to `acme`, and writes `block` as its block of the user
  config. The policy then reads `block` from the user layer, the layer that may turn on an agent.
  """
  @spec namespaced!(Path.t(), map(), map()) :: :ok
  def namespaced!(root, env, block) do
    TestRepo.git!(root, ["config", "--local", "vf.namespace", "acme"])
    user_config!(env, %{"acme" => block})
  end

  @doc "The policy of the repository at `root`, as `Vf.Config.load/3` resolves it for `env`."
  @spec policy(Path.t(), map()) :: Vf.Config.Policy.t()
  def policy(root, env) do
    {:ok, loaded} = Config.load(root, Config.user_file(env), env)
    loaded.policy
  end

  @doc "The context of a run of `argv` in the repository at `root`, through `backend`."
  @spec cx(Path.t(), map(), [String.t()], module()) :: Cx.t()
  def cx(root, env, argv, backend \\ Vf.Git.Wrapper) do
    %Cx{
      event_id: UUID.v7(),
      repo: Repo.new(root, env, backend),
      policy: policy(root, env),
      actor: %Actor{kind: :unknown},
      env: env,
      cwd: root,
      argv: argv
    }
  end

  @doc "The attestation ledger of the repository at `root`."
  @spec ledger(Path.t(), map()) :: Ledger.t()
  def ledger(root, env), do: %Ledger{root: root, backend: Vf.Git.Wrapper, env: env}

  @doc "The standard output that a run has added to its context, as one binary."
  @spec output(Cx.t()) :: String.t()
  def output(%Cx{output: output}), do: IO.iodata_to_binary(output)

  @doc "The `commit` event payloads that a context has emitted."
  @spec commit_events(Cx.t()) :: [map()]
  def commit_events(%Cx{emitted: emitted}) do
    for %{kind: :commit, payload: payload} <- emitted, do: payload
  end

  @doc "Writes a `just` that lists `codes` as recipes, and exits with each recipe's code."
  @spec fake_just!(Path.t(), %{String.t() => non_neg_integer()}) :: Path.t()
  def fake_just!(bin, codes) do
    File.mkdir_p!(bin)
    path = Path.join(bin, "just")
    dump = JSON.encode!(%{"recipes" => Map.new(Map.keys(codes), &{&1, %{}})})

    cases =
      for {name, code} <- codes,
          do: "  #{name}) echo \"ran #{name}\"; exit #{code} ;;\n"

    File.write!(path, """
    #!/bin/sh
    if [ "$1" = "--dump" ]; then
      printf '%s' '#{dump}'
      exit 0
    fi
    case "$1" in
    #{cases}  *) exit 1 ;;
    esac
    """)

    File.chmod!(path, 0o755)
    path
  end

  defmodule Recorder do
    @moduledoc """
    A runner that sends the command spec it was given to the test process, and then answers with a fake
    agent's script. The state is `{test_pid, script}`.
    """

    @doc "Runs `spec` as the fake answers, and tells the test process what it was asked to run."
    @spec run({pid(), Fake.t()}, Vf.Commit.Agent.CommandSpec.t(), boolean()) ::
            {:ok, Vf.Commit.Agent.RawOutput.t()}
    def run({test, script}, spec, needs_pty?) do
      send(test, {:spec, spec})
      Fake.run(script, spec, needs_pty?)
    end
  end

  defmodule Backend do
    @moduledoc """
    The git wrapper with hooks, for tests (test-only). Every `Vf.Git.Backend` callback goes to
    `Vf.Git.Wrapper`. A test sets a hook for a callback name, and the hook runs before the call. It
    returns `:continue` to let the call go on, or `{:return, value}` to answer in its place. A test can
    therefore move a branch between two steps of the commit, or make one step fail.
    """

    @hooks_key {__MODULE__, :hooks}

    for {name, arity} <- GitBackend.behaviour_info(:callbacks) do
      args = Macro.generate_arguments(arity, __MODULE__)

      @doc false
      def unquote(name)(unquote_splicing(args)) do
        case run_hook(unquote(name), [unquote_splicing(args)]) do
          {:return, value} -> value
          :continue -> apply(Wrapper, unquote(name), [unquote_splicing(args)])
        end
      end
    end

    @doc "Sets the hook of the callback `name` for this process: `fun` takes the callback's arguments."
    @spec hook(atom(), (list() -> :continue | {:return, term()})) :: :ok
    def hook(name, fun) do
      Process.put(@hooks_key, Map.put(Process.get(@hooks_key, %{}), name, fun))
      :ok
    end

    @doc "Sets a hook that runs `fun` on the next call of `name` only, and lets the calls after it go on."
    @spec hook_once(atom(), (list() -> :continue | {:return, term()})) :: :ok
    def hook_once(name, fun) do
      hook(name, fn args ->
        hook(name, fn _args -> :continue end)
        fun.(args)
      end)
    end

    defp run_hook(name, args) do
      case Map.get(Process.get(@hooks_key, %{}), name) do
        nil -> :continue
        fun -> fun.(args)
      end
    end
  end
end
