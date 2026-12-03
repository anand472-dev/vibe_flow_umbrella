defmodule Vf.Pipeline.GitTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Vf.Config.Policy
  alias Vf.Pipeline
  alias Vf.Pipeline.{FakeAction, TestSpool}
  alias Vf.Schema.{Actor, Envelope, Kinds}
  alias Vf.TestRepo

  @env %{"PATH" => System.get_env("PATH", "")}

  # Each test gets its own copy of the template repository, in the system temp directory.
  setup do
    dir = Path.join(System.tmp_dir!(), "vf_pipeline_repo_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: TestRepo.copy(dir)}
  end

  defp policy(values \\ %{}), do: %Policy{values: values, sources: %{}}

  defp opts(dir, extra \\ []) do
    Keyword.merge(
      [
        cwd: dir,
        env: @env,
        policy: policy(),
        spool: {TestSpool, TestSpool.handle()},
        machine: "sha256:0000000000000000",
        vf_version: "0.1.0"
      ],
      extra
    )
  end

  defp batch! do
    assert_received {:batch, batch}
    batch
  end

  defp kinds(batch), do: Enum.map(batch, & &1.kind)

  defp with_stderr(fun) do
    parent = self()
    stderr = capture_io(:stderr, fn -> send(parent, {:result, fun.()}) end)
    assert_received {:result, result}
    {result, stderr}
  end

  # Writes the files and commits them, through the backend of the run's repository.
  defp commit_act(names) do
    fn cx ->
      %{root: root, handle: handle, backend: backend} = cx.repo
      Enum.each(names, &File.write!(Path.join(root, &1), "content of #{&1}\n"))
      :ok = backend.add(handle, names)
      {:ok, _sha} = backend.commit(handle, "add files", false)
      {:ok, :pass, cx}
    end
  end

  defp heartbeat(entity),
    do: %Kinds.Waka{entity: entity, type: :file, time: 1.0, plugin: "vf", vf: %{}}

  # Runs a no-op repository action in `dir`, and returns the command event that it records.
  defp command_event(dir) do
    FakeAction.put(needs: :repo)
    assert Pipeline.run(FakeAction, ["commit"], opts(dir)) == 0
    List.last(batch!())
  end

  test "PL-2: a record that fails after act exits 75, names the record, and keeps the commit", %{
    dir: dir
  } do
    FakeAction.put(act: commit_act(["a.txt"]))
    spool = {TestSpool, TestSpool.handle(self(), :disk_full)}

    {code, stderr} =
      with_stderr(fn -> Pipeline.run(FakeAction, ["commit"], opts(dir, spool: spool)) end)

    assert code == 75
    assert stderr =~ "the work happened, but it was not recorded"
    assert TestRepo.git!(dir, ["log", "-1", "--format=%s"]) == "add files"
  end

  test "PL-15: with waka enabled, one waka event per heartbeat, before the command, in one batch",
       %{dir: dir} do
    FakeAction.put(act: commit_act(["a.txt", "b.txt", "c.txt"]))
    test = self()

    waka = fn command, _policy ->
      send(test, {:built, command.kind})
      [heartbeat("a.txt"), heartbeat("b.txt"), heartbeat("c.txt")]
    end

    waka_policy = policy(%{"waka.enabled" => {:bool, true}})

    assert Pipeline.run(FakeAction, ["commit"], opts(dir, policy: waka_policy, waka: waka)) == 0
    assert_received {:built, :command}
    assert kinds(batch!()) == [:trace, :waka, :waka, :waka, :command]
  end

  test "PL-16: with waka disabled, no waka event is written, and the command is still written", %{
    dir: dir
  } do
    FakeAction.put(act: commit_act(["a.txt", "b.txt", "c.txt"]))
    test = self()

    waka = fn _command, _policy ->
      send(test, :built)
      [heartbeat("a.txt")]
    end

    assert Pipeline.run(FakeAction, ["commit"], opts(dir, waka: waka)) == 0
    refute_received :built
    assert kinds(batch!()) == [:trace, :command]
  end

  test "PL-17: the trace has no repository, branch, worktree or human, and the command event has them",
       %{dir: dir} do
    branch_dir = dir <> "_feature"
    on_exit(fn -> File.rm_rf!(branch_dir) end)
    TestRepo.git!(dir, ["worktree", "add", "-q", "-b", "feature/x", branch_dir])
    FakeAction.put(act: commit_act(["a.txt"]))
    actor = %Actor{kind: :human, human: "user:0123456789abcdef", detected_by: ["env"]}

    assert Pipeline.run(FakeAction, ["commit"], opts(branch_dir, actor: actor)) == 0
    assert [trace, command] = batch!()

    assert trace.kind == :trace

    assert trace.repo == nil and trace.branch == nil and trace.worktree == nil and
             trace.backend == nil

    assert trace.actor.human == nil
    refute Envelope.to_json(trace) =~ "feature/x"
    refute Envelope.to_json(trace) =~ Path.basename(branch_dir)

    assert command.repo =~ ~r/\Ar:[0-9a-f]{16}\z/
    assert command.branch == "feature/x"
    assert command.worktree == Path.basename(branch_dir)
    assert command.actor.human == "user:0123456789abcdef"
    assert command.backend == :wrapper
  end

  test "a repository with no commit records an empty root and no branch", %{dir: dir} do
    empty = dir <> "_empty"
    on_exit(fn -> File.rm_rf!(empty) end)
    File.mkdir_p!(empty)
    TestRepo.git!(empty, ["init", "-q", "-b", "main"])

    command = command_event(empty)
    assert command.repo =~ ~r/\Ar:[0-9a-f]{16}\z/
    assert command.branch == nil
  end

  test "the origin remote is part of the repository id", %{dir: dir} do
    plain = command_event(dir).repo
    TestRepo.git!(dir, ["remote", "add", "origin", "git@github.com:o/r.git"])

    assert command_event(dir).repo != plain
  end

  test "the policy of the repository selects the backend of the command", %{dir: dir} do
    FakeAction.put(needs: :repo)
    cli_policy = policy(%{"git.backend" => {:str, "cli"}})

    # The cli backend refuses every call, so the record keeps its command event with no branch.
    assert Pipeline.run(FakeAction, ["commit"], opts(dir, policy: cli_policy)) == 0
    command = List.last(batch!())
    assert command.backend == :cli
    assert command.branch == nil
  end

  test "a policy file that cannot be read stops a repository run with exit 2", %{dir: dir} do
    TestRepo.git!(dir, ["config", "vf.namespace", "acme"])
    xdg = dir <> "_xdg"
    on_exit(fn -> File.rm_rf!(xdg) end)
    File.mkdir_p!(xdg)
    env = Map.put(@env, "XDG_CONFIG_HOME", xdg)
    File.write!(Vf.Config.user_file(env), "{not json")
    FakeAction.put(needs: :repo)

    {code, stderr} =
      with_stderr(fn -> Pipeline.run(FakeAction, ["commit"], cwd: dir, env: env, spool: nil) end)

    assert code == 2
    assert stderr =~ "vf commit: policy:"
  end
end
