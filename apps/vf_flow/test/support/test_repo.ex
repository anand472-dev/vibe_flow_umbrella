defmodule Vf.Flow.TestRepo do
  alias Vf.TestRepo.Tmp

  @moduledoc """
  Repositories and runs for the flow tests. A repository is made from a template, so a test does not
  build one with git. `fresh/1` gives a path that does not exist yet, and `plain/1`, `empty/1` and
  `rich/1` make a repository there:

    * `plain/1`: the `Vf.TestRepo` template, on `main`, with one commit.
    * `empty/1`: a repository with no commit, on `main`.
    * `rich/1`: a repository that `vf init` has set up. `dev` is one commit ahead of `master`, the tag
      `v1.2.0` is on `master`, the topic `feature/x-y` is at `dev` with its keys, and HEAD is on `dev`.

  A template has no worktree, because a copied worktree would point back at the template. A verb that
  adds a worktree is run in the copy.

  The helpers that change a repository write through `Vf.Git.Wrapper`. The templates use `git!/2` for
  the one tag they cannot make through the wrapper.
  """

  import ExUnit.Assertions
  import ExUnit.CaptureIO

  alias Vf.Config.Policy
  alias Vf.Flow.{FlowConfig, Init, Store, TestSpool}
  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Pipeline
  alias Vf.Pipeline.{Cx, Reflog, Repo}
  alias Vf.Schema.{Actor, UUID}

  @rich_key {__MODULE__, :rich}
  @rich_lock {__MODULE__, :rich_build}

  @doc """
  Returns a new empty directory for one test, and removes it when the test ends. The repositories of
  the test are made under it, with `fresh/2`.
  """
  @spec scratch() :: Path.t()
  def scratch do
    dir = make_scratch()
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  @doc "Returns a path under `scratch` that does not exist yet, named `tag`."
  @spec fresh(Path.t(), String.t()) :: Path.t()
  def fresh(scratch, tag), do: Path.join(scratch, tag)

  @doc "Returns `dir` with its symbolic links resolved, as git reports it."
  @spec real(Path.t()) :: Path.t()
  def real(dir) do
    {out, 0} = System.cmd("sh", ["-c", "pwd -P"], cd: dir)
    String.trim(out)
  end

  @doc "Makes the `Vf.TestRepo` template copy at `dest`: `main`, with one commit."
  @spec plain(Path.t()) :: Path.t()
  def plain(dest), do: real(Vf.TestRepo.copy(dest))

  @doc "Makes a repository with no commit at `dest`, on `main`, with an identity and no signing."
  @spec empty(Path.t()) :: Path.t()
  def empty(dest) do
    File.mkdir_p!(dest)
    dir = real(dest)
    :ok = Wrapper.init(handle(dir), "main")
    identity(dir)
    dir
  end

  @doc "Copies the rich template to `dest`. See the module documentation for what it holds."
  @spec rich(Path.t()) :: Path.t()
  def rich(dest) do
    File.cp_r!(rich_template(), dest)
    real(dest)
  end

  @doc "Returns the policy of a run, with the values given."
  @spec policy(map()) :: Policy.t()
  def policy(values \\ %{}), do: %Policy{values: values, sources: %{}}

  @doc "Returns the handle of the repository at `dir`, with no environment."
  @spec handle(Path.t()) :: Backend.handle()
  def handle(dir), do: Backend.handle(dir, %{})

  @doc """
  Returns the context of an action run in `dir` with `argv`. The options are `:backend` (the wrapper
  by default), `:fail` (the rule of `Vf.Flow.FaultyBackend`, kept in the handle's environment),
  `:policy` (the values) and `:env` (the environment of the run, empty by default).
  """
  @spec cx(Path.t(), [String.t()], keyword()) :: Cx.t()
  def cx(dir, argv, opts \\ []) do
    env = fault_env(Keyword.get(opts, :fail))

    repo = %Repo{
      root: dir,
      handle: Backend.handle(dir, env),
      backend: Keyword.get(opts, :backend, Wrapper)
    }

    %Cx{
      event_id: UUID.v7(),
      repo: repo,
      policy: policy(Keyword.get(opts, :policy, %{})),
      actor: %Actor{kind: :unknown},
      env: Keyword.get(opts, :env, %{}),
      argv: argv
    }
  end

  defp fault_env(nil), do: %{}
  defp fault_env(rule), do: %{fail: rule}

  @doc "Runs the preflight and then the act of `action` on `cx`, as the pipeline does, without recording."
  @spec act(module(), Cx.t()) :: term()
  def act(action, cx) do
    with {:ok, cx} <- action.preflight(cx), do: action.act(cx)
  end

  @doc """
  Runs `action` through the pipeline in `dir` with `argv`. It returns the exit code, and the standard
  output and standard error. A batch the run records goes to the calling test as `{:batch, batch}`.
  """
  @spec run(module(), [String.t()], Path.t(), keyword()) :: %{
          code: integer(),
          out: String.t(),
          err: String.t()
        }
  def run(action, argv, dir, opts \\ []) do
    me = self()

    err =
      capture_io(:stderr, fn ->
        out =
          capture_io(fn ->
            send(me, {:run, Pipeline.run(action, argv, pipeline_opts(dir, opts))})
          end)

        send(me, {:out, out})
      end)

    assert_received {:run, code}
    assert_received {:out, out}
    %{code: code, out: out, err: err}
  end

  @doc "Returns the most recent batch that the calling test received, and drops the older ones, or `nil`."
  @spec last_batch(term()) :: [map()] | nil
  def last_batch(found \\ nil) do
    receive do
      {:batch, batch} -> last_batch(batch)
    after
      0 -> found
    end
  end

  @doc "Returns the options of a pipeline run in `dir`, with `opts` taking precedence."
  @spec pipeline_opts(Path.t(), keyword()) :: keyword()
  def pipeline_opts(dir, opts \\ []) do
    Keyword.merge(
      [
        cwd: dir,
        env: %{},
        policy: policy(),
        spool: {TestSpool, TestSpool.handle()},
        machine: "sha256:0000000000000000",
        vf_version: "0.1.0"
      ],
      opts
    )
  end

  @doc "Sets `key` to `value` in the local config of `dir`."
  @spec set_config(Path.t(), String.t(), String.t()) :: :ok
  def set_config(dir, key, value), do: Wrapper.config_set(handle(dir), key, value)

  @doc "Returns the `{key, value}` pairs of the local config of `dir` whose key matches `pattern`."
  @spec config(Path.t(), String.t()) :: [{String.t(), String.t()}]
  def config(dir, pattern) do
    {:ok, entries} = Wrapper.config_list(handle(dir), pattern)
    entries
  end

  @doc "Returns the commit of a local branch, or `nil` when it does not exist."
  @spec tip(Path.t(), String.t()) :: String.t() | nil
  def tip(dir, branch) do
    {:ok, commit} = Store.tip(repo(dir), branch)
    commit
  end

  @doc "Returns the model that the `gitflow.*` keys of `dir` record."
  @spec model(Path.t()) :: FlowConfig.t()
  def model(dir) do
    {:ok, cfg} = FlowConfig.load(repo(dir))
    cfg
  end

  @doc "Returns the repository at `dir`, as the verbs see it."
  @spec repo(Path.t()) :: Repo.t()
  def repo(dir), do: %Repo{root: dir, handle: handle(dir), backend: Wrapper}

  @doc """
  Adds an empty commit on top of `branch` and moves `branch` to it, without a checkout. It returns the
  commit. The commit has the tree of the index, which is the tree of HEAD in these repositories.
  """
  @spec commit_on(Path.t(), String.t(), String.t()) :: String.t()
  def commit_on(dir, branch, message) do
    parent = tip(dir, branch)
    {:ok, commit} = Wrapper.commit_index(handle(dir), parent, message)
    :ok = update_ref(dir, branch, commit, parent || :absent)
    commit
  end

  @doc "Moves the local branch `branch` to `new`, when it is at `old` (or does not exist, for `:absent`)."
  @spec update_ref(Path.t(), String.t(), String.t(), String.t() | :absent) :: :ok
  def update_ref(dir, branch, new, old) do
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, "refs/heads/" <> branch, new, old)
    Wrapper.ref_commit(tx, Reflog.message("test", UUID.v7()))
  end

  @doc "Writes `content` to `name` in the working tree of `dir`, stages it, and commits it on HEAD."
  @spec commit_file(Path.t(), String.t(), String.t(), String.t()) :: String.t()
  def commit_file(dir, name, content, message) do
    File.write!(Path.join(dir, name), content)
    :ok = Wrapper.add(handle(dir), [name])
    {:ok, commit} = Wrapper.commit(handle(dir), message, false)
    commit
  end

  @doc "Runs `vf init` through the pipeline in `dir`, with the arguments `args`, and asserts it succeeded."
  @spec init!(Path.t(), [String.t()]) :: :ok
  def init!(dir, args \\ []) do
    %{code: 0} = run(Init, ["init" | args], dir)
    :ok
  end

  defp make_scratch do
    dir =
      Tmp.dir("vf_flow_")

    File.mkdir_p!(dir)
    real(dir)
  end

  defp identity(dir) do
    :ok = Wrapper.config_set(handle(dir), "user.name", "vf test")
    :ok = Wrapper.config_set(handle(dir), "user.email", "test@vf.invalid")
    :ok = Wrapper.config_set(handle(dir), "commit.gpgsign", "false")
  end

  defp rich_template do
    case :persistent_term.get(@rich_key, nil) do
      nil -> :global.trans({@rich_lock, self()}, &build_rich_once/0)
      path -> path
    end
  end

  defp build_rich_once do
    case :persistent_term.get(@rich_key, nil) do
      nil ->
        # The build runs in its own process. Its `vf init` sends a batch to the process that runs it, and
        # that batch must not reach the test that happened to build the template first.
        path = Task.async(&build_rich/0) |> Task.await(:infinity)
        :persistent_term.put(@rich_key, path)
        path

      path ->
        path
    end
  end

  defp build_rich do
    dir = Path.join(make_scratch(), "rich")
    plain(dir)
    init!(dir)

    commit_on(dir, "dev", "dev is one commit ahead")
    Vf.TestRepo.git!(dir, ["tag", "v1.2.0", "master"])
    :ok = update_ref(dir, "feature/x-y", tip(dir, "dev"), :absent)

    for {name, value} <- [
          {"base", "dev"},
          {"vfinstance", "evt-x-y"},
          {"vfstartedat", "2026-12-01T00:00:00Z"}
        ] do
      :ok = Wrapper.config_set(handle(dir), "gitflow.branch.feature/x-y.#{name}", value)
    end

    {:ok, %{status: 0}} = Wrapper.run(handle(dir), ["symbolic-ref", "HEAD", "refs/heads/dev"])
    dir
  end
end
