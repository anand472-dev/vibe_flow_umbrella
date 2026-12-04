defmodule Vf.MainCompositeTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false
  alias Vf.TestRepo.Tmp

  import ExUnit.CaptureIO

  alias Vf.Main
  alias Vf.Spool
  alias Vf.Spool.PathEnv
  alias Vf.TestRepo

  # Every run gets its own state and config directories under a scratch directory, so no test touches
  # the real state of the machine. The repository is set up through `vf init`, with HEAD on dev, and a
  # topic `feature/x` is started in its worktree. The spool then holds the events of those two runs.
  setup do
    scratch = Tmp.dir("vf_main_composite_")
    on_exit(fn -> File.rm_rf!(scratch) end)

    env = %{
      "VF_STATE_DIR" => Path.join(scratch, "state"),
      "XDG_CONFIG_HOME" => Path.join(scratch, "config")
    }

    repo = TestRepo.copy(Path.join(scratch, "repo"))
    assert %{code: 0} = vf(["init"], repo, env)
    TestRepo.git!(repo, ["switch", "-q", "dev"])
    assert %{code: 0} = vf(["start", "feature/x"], repo, env)

    %{scratch: scratch, env: env, repo: repo, worktree: Path.join([repo, ".wt", "feature/x"])}
  end

  describe "rebase" do
    test "rebases the topic onto its base, prints it, and records the run with its flow event", ctx do
      commit_in(ctx.worktree, "topic.txt", "topic\n", "topic work")
      commit_in(ctx.repo, "dev.txt", "dev\n", "dev work")

      assert %{code: 0, out: "rebase: done\n", err: ""} = vf(["rebase"], ctx.worktree, ctx.env)

      assert :rebase in flow_ops(ctx.env)
      assert %{command: ["vf", "rebase"], exit_code: 0, result: :pass} = last_command(ctx.env)
    end

    test "a conflict exits 3, prints how to continue, and records the stopped run", ctx do
      commit_in(ctx.worktree, "README.md", "topic\n", "topic readme")
      commit_in(ctx.repo, "README.md", "dev\n", "dev readme")

      assert %{code: 3, out: out} = vf(["rebase"], ctx.worktree, ctx.env)
      assert out =~ "vf rebase --continue"
      assert %{exit_code: 3, result: :stopped} = last_command(ctx.env)
    end

    test "--continue after the conflict is resolved exits 0, and records the rebase", ctx do
      commit_in(ctx.worktree, "README.md", "topic\n", "topic readme")
      commit_in(ctx.repo, "README.md", "dev\n", "dev readme")
      assert %{code: 3} = vf(["rebase"], ctx.worktree, ctx.env)

      File.write!(Path.join(ctx.worktree, "README.md"), "resolved\n")
      TestRepo.git!(ctx.worktree, ["add", "README.md"])

      assert %{code: 0, out: "rebase: done\n"} = vf(["rebase", "--continue"], ctx.worktree, ctx.env)
      assert :rebase in flow_ops(ctx.env)
      assert %{exit_code: 0} = last_command(ctx.env)
    end

    test "--abort exits 0 and puts the topic back", ctx do
      topic = commit_in(ctx.worktree, "README.md", "topic\n", "topic readme")
      commit_in(ctx.repo, "README.md", "dev\n", "dev readme")
      assert %{code: 3} = vf(["rebase"], ctx.worktree, ctx.env)

      assert %{code: 0, out: "rebase: aborted\n"} = vf(["rebase", "--abort"], ctx.worktree, ctx.env)
      assert TestRepo.git!(ctx.repo, ["rev-parse", "feature/x"]) == topic
    end

    test "--continue with no run in progress exits 2, and records nothing", ctx do
      before = length(recorded(ctx.env))

      assert %{code: 2, err: err} = vf(["rebase", "--continue"], ctx.worktree, ctx.env)
      assert err =~ "vf rebase: no rebase run is in progress"
      assert length(recorded(ctx.env)) == before
    end
  end

  describe "update" do
    test "moves a topic with no commits of its own forward to its base, and records the run", ctx do
      dev = commit_in(ctx.repo, "dev.txt", "dev\n", "dev work")

      assert %{code: 0, out: "update: done\n"} = vf(["update"], ctx.worktree, ctx.env)
      assert TestRepo.git!(ctx.repo, ["rev-parse", "feature/x"]) == dev
      assert :update in flow_ops(ctx.env)
    end

    test "dev is rebased onto master when master has a commit that dev does not", ctx do
      commit_in(ctx.repo, "dev.txt", "dev\n", "dev work")
      TestRepo.git!(ctx.repo, ["switch", "-q", "master"])
      commit_in(ctx.repo, "hotfix.txt", "hotfix\n", "hotfix on master")
      TestRepo.git!(ctx.repo, ["switch", "-q", "dev"])

      assert %{code: 0, out: "update: done\n"} = vf(["update"], ctx.repo, ctx.env)
      assert File.exists?(Path.join(ctx.repo, "hotfix.txt"))
      assert File.exists?(Path.join(ctx.repo, "dev.txt"))
    end
  end

  describe "sync" do
    test "fetches origin, brings the bases up to it, rebases the topic, and records the run", ctx do
      origin = TestRepo.copy(Path.join(ctx.scratch, "origin"))
      assert %{code: 0} = vf(["init"], origin, ctx.env)
      TestRepo.git!(origin, ["switch", "-q", "dev"])
      clone = Path.join(ctx.scratch, "clone")
      assert %{code: 0} = vf(["clone", origin, clone], ctx.scratch, ctx.env)
      TestRepo.git!(clone, ["switch", "-q", "main"])
      assert %{code: 0} = vf(["start", "feature/y"], clone, ctx.env)

      remote = commit_in(origin, "remote.txt", "remote\n", "remote work")

      topic_worktree = Path.join([clone, ".wt", "feature/y"])
      assert %{
               code: 0,
               out:
                 "feature/y: not pushed, so there is nothing to fast-forward\nSKIP retest: no justfile in the repository\nsync: done\n"
             } =
               vf(["sync"], topic_worktree, ctx.env)
      assert TestRepo.git!(clone, ["rev-parse", "dev"]) == remote
      assert :other in flow_ops(ctx.env)
    end

    test "a repository with no origin is a failed fetch, and exits 2", ctx do
      assert %{code: 2, err: err} = vf(["sync"], ctx.worktree, ctx.env)
      assert err =~ "vf sync: could not fetch origin"
    end
  end

  describe "a run in progress" do
    test "refuses a new update, exits 2, and records nothing for the refusal", ctx do
      commit_in(ctx.worktree, "README.md", "topic\n", "topic readme")
      commit_in(ctx.repo, "README.md", "dev\n", "dev readme")
      assert %{code: 3} = vf(["rebase"], ctx.worktree, ctx.env)
      before = length(recorded(ctx.env))

      assert %{code: 2, err: err} = vf(["update"], ctx.worktree, ctx.env)
      assert err =~ "a run of rebase is in progress"
      assert length(recorded(ctx.env)) == before
    end

    test "a state file that is corrupt exits 2, and records nothing", ctx do
      File.write!(Path.join([ctx.repo, ".git", "vf-composite.json"]), "{broken")
      before = length(recorded(ctx.env))

      assert %{code: 2, err: err} = vf(["sync"], ctx.worktree, ctx.env)
      assert err =~ "the state of the composite run is corrupt"
      assert length(recorded(ctx.env)) == before
    end
  end

  # Writes `content` to `file` in `dir`, commits it on the branch checked out there, and returns the commit.
  defp commit_in(dir, file, content, message) do
    File.write!(Path.join(dir, file), content)
    TestRepo.git!(dir, ["add", file])
    TestRepo.git!(dir, ["commit", "-q", "-m", message])
    TestRepo.git!(dir, ["rev-parse", "HEAD"])
  end

  # Runs `vf` through the entry, and returns the exit code with what it printed on each stream.
  defp vf(argv, cwd, env) do
    test = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(test, {:code, Main.run(argv, cwd, env)}) end)
        send(test, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    %{code: code, out: stdout, err: stderr}
  end

  # The events the spool holds, read back through vf_spool. A spool that was never created holds none.
  defp recorded(env) do
    case Spool.open_spool_read_only(%PathEnv{vf_state_dir: env["VF_STATE_DIR"]}) do
      {:ok, nil} ->
        []

      {:ok, handle} ->
        {:ok, events} = Spool.read_events(handle)
        events
    end
  end

  defp flow_ops(env) do
    for %{kind: :flow, data: {:flow, %{op: op}}} <- recorded(env), do: op
  end

  defp last_command(env) do
    [%{data: {:command, command}} | _rest] =
      env |> recorded() |> Enum.filter(&(&1.kind == :command)) |> Enum.reverse()

    command
  end
end
