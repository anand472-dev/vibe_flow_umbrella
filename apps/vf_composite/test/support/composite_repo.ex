defmodule Vf.Composite.TestRepo do
  @moduledoc """
  Repositories and runs for the composite tests. A repository is a copy of the `Vf.TestRepo` template,
  set up with `init/1` (the flow keys, `master` and `dev`, with HEAD on `dev`). Each change goes through
  `Vf.Git.Wrapper`, and each verb runs through `Vf.Pipeline.run/3` with an in-memory spool.

  `start/2` starts a topic in its own worktree, as `vf start` does, and returns the worktree. A test that
  needs a rebase to fail or a remap to fail builds its context with `cx/3`, which takes a backend.
  """

  import ExUnit.Assertions
  import ExUnit.CaptureIO

  alias Vf.Composite.TestSpool
  alias Vf.Config.Policy
  alias Vf.Flow.{Init, Start, Store}
  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Pipeline
  alias Vf.Pipeline.{Cx, Repo}
  alias Vf.Schema.{Actor, UUID}
  alias Vf.TestRepo.Tmp

  @doc """
  Returns a new empty directory for one test, removed when the test ends. The repositories of the test
  are made under it.
  """
  @spec scratch() :: Path.t()
  def scratch do
    dir = Tmp.dir("vf_composite_")
    File.mkdir_p!(dir)
    dir = real(dir)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  @doc "Returns `dir` with its symbolic links resolved, as git reports it."
  @spec real(Path.t()) :: Path.t()
  def real(dir) do
    {out, 0} = System.cmd("sh", ["-c", "pwd -P"], cd: dir)
    String.trim(out)
  end

  @doc "Copies the `Vf.TestRepo` template to `dest`: `main`, with one commit."
  @spec plain(Path.t()) :: Path.t()
  def plain(dest), do: real(Vf.TestRepo.copy(dest))

  @doc "Makes a repository at `dest` that `vf init` has set up, with HEAD on `dev`."
  @spec init(Path.t()) :: Path.t()
  def init(dest) do
    dir = plain(dest)
    assert %{code: 0} = run(Init, ["init"], dir)
    :ok = Wrapper.switch(handle(dir), "dev")
    dir
  end

  @doc "Starts the topic `topic` through `vf start`, and returns the path of its worktree."
  @spec start(Path.t(), String.t()) :: Path.t()
  def start(dir, topic) do
    assert %{code: 0} = run(Start, ["start", topic], dir)
    Path.join([dir, ".wt", topic])
  end

  @doc "Returns the repository at `dir`, as the verbs see it, with the wrapper as its backend."
  @spec repo(Path.t()) :: Repo.t()
  def repo(dir), do: %Repo{root: dir, handle: handle(dir), backend: Wrapper}

  @doc "Returns the handle of the repository at `dir`, with no environment."
  @spec handle(Path.t()) :: Backend.handle()
  def handle(dir), do: Backend.handle(dir, %{})

  @doc "Returns the commit of the local branch `branch`, or `nil` when it does not exist."
  @spec tip(Path.t(), String.t()) :: String.t() | nil
  def tip(dir, branch) do
    {:ok, commit} = Store.tip(repo(dir), branch)
    commit
  end

  @doc "Returns the commit that HEAD names in `dir`."
  @spec head(Path.t()) :: String.t()
  def head(dir) do
    {:ok, commit} = Wrapper.ref_tip(handle(dir), "HEAD")
    commit
  end

  @doc "Writes `content` to `name` in `dir`, stages it, and commits it on the branch that HEAD names there."
  @spec commit_file(Path.t(), String.t(), String.t(), String.t()) :: String.t()
  def commit_file(dir, name, content, message) do
    File.write!(Path.join(dir, name), content)
    :ok = Wrapper.add(handle(dir), [name])
    {:ok, commit} = Wrapper.commit(handle(dir), message, false)
    commit
  end

  @doc "Moves the local branch `branch` to `commit`, when it is at `old` (`:absent` when it does not exist)."
  @spec move_branch(Path.t(), String.t(), String.t(), String.t() | :absent) :: :ok
  def move_branch(dir, branch, commit, old) do
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, "refs/heads/" <> branch, commit, old)
    Wrapper.ref_commit(tx, "vf test: move #{branch}")
  end

  @doc """
  Adds a commit with the tree of the index on top of `branch`, without a checkout, and moves `branch` to
  it. It returns the commit.
  """
  @spec commit_on(Path.t(), String.t(), String.t()) :: String.t()
  def commit_on(dir, branch, message) do
    parent = tip(dir, branch)
    {:ok, commit} = Wrapper.commit_index(handle(dir), parent, message)
    :ok = move_branch(dir, branch, commit, parent || :absent)
    commit
  end

  @doc "Deletes the local branch `branch`, which must exist."
  @spec delete_branch(Path.t(), String.t()) :: :ok
  def delete_branch(dir, branch) do
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_delete(tx, "refs/heads/" <> branch, tip(dir, branch))
    Wrapper.ref_commit(tx, "vf test: delete #{branch}")
  end

  @doc "Sets `key` to `value` in the local config of `dir`."
  @spec set_config(Path.t(), String.t(), String.t()) :: :ok
  def set_config(dir, key, value), do: Wrapper.config_set(handle(dir), key, value)

  @doc "Removes `key` from the local config of `dir`, when it is set."
  @spec unset_config(Path.t(), String.t()) :: :ok
  def unset_config(dir, key) do
    {:ok, %{status: status}} = Wrapper.run(handle(dir), ["config", "--local", "--unset", key])
    assert status in [0, 5]
    :ok
  end

  @doc "Returns the path of the state file of the composite run in the repository at `dir`."
  @spec state_file(Path.t()) :: Path.t()
  def state_file(dir), do: Path.join([dir, ".git", "vf-composite.json"])

  @doc "Attests `commit` as a passing gate, through the ledger, so the commit has a note."
  @spec attest(Path.t(), String.t(), String.t()) :: :ok
  def attest(dir, commit, event_id) do
    ledger = %Ledger{root: dir, backend: Wrapper, env: %{}}

    attestation = %Attestation{
      v: 1,
      commit: commit,
      tree: String.duplicate("b", 40),
      actor: %Actor{kind: :human, human: "user:0123456789abcdef"},
      gates: %GateResult{result: :pass},
      event_id: event_id,
      vf_version: "0.1.0"
    }

    {:ok, staged} = Ledger.stage_note(ledger, attestation)
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Ledger.write_in_tx(ledger, tx, staged)
    :ok = Wrapper.ref_commit(tx, "vf test: attest #{commit}")
  end

  @doc "Returns the attestations that the ledger reads for `commit` in `dir`."
  @spec attestations(Path.t(), String.t()) :: [Attestation.t()]
  def attestations(dir, commit) do
    {:ok, found} = Ledger.read(%Ledger{root: dir, backend: Wrapper, env: %{}}, commit)
    found
  end

  @doc "Runs `action` through the pipeline in `dir` with `argv`. Returns the exit code, stdout and stderr."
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

  @doc "Returns the most recent batch the calling test received, or `nil`. Older batches are dropped."
  @spec last_batch(term()) :: [map()] | nil
  def last_batch(found \\ nil) do
    receive do
      {:batch, batch} -> last_batch(batch)
    after
      0 -> found
    end
  end

  @doc """
  Returns the context of an action run in `dir` with `argv`, for calling `preflight/1` and `act/1`
  directly. `:backend` is the backend module (the wrapper by default), `:fail` is a fault rule
  for `Vf.Composite.FaultyBackend`, and `:values` are the policy values.
  """
  @spec cx(Path.t(), [String.t()], keyword()) :: Cx.t()
  def cx(dir, argv, opts \\ []) do
    env = if rule = opts[:fail], do: %{fail: rule}, else: %{}

    repo = %Repo{
      root: dir,
      handle: Backend.handle(dir, env),
      backend: Keyword.get(opts, :backend, Wrapper)
    }

    %Cx{
      event_id: UUID.v7(),
      repo: repo,
      policy: policy(Keyword.get(opts, :values, %{})),
      actor: %Actor{kind: :unknown},
      env: %{},
      cwd: dir,
      argv: argv
    }
  end

  @doc "Returns a policy with the values given."
  @spec policy(map()) :: Policy.t()
  def policy(values \\ %{}), do: %Policy{values: values, sources: %{}}

  defp pipeline_opts(dir, opts) do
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
end
