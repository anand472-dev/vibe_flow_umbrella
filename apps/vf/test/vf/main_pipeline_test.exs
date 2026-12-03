defmodule Vf.MainPipelineTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.CLI.Commands
  alias Vf.Main
  alias Vf.Spool
  alias Vf.Spool.PathEnv
  alias Vf.TestRepo

  # Every run gets its own state directory and config directory under a scratch directory, so no
  # test reads or writes the real state of the machine.
  setup do
    scratch =
      Path.join(System.tmp_dir!(), "vf_main_pipeline_#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm_rf!(scratch) end)

    env = %{
      "VF_STATE_DIR" => Path.join(scratch, "state"),
      "XDG_CONFIG_HOME" => Path.join(scratch, "config")
    }

    %{scratch: scratch, env: env, repo: TestRepo.copy(Path.join(scratch, "repo"))}
  end

  describe "init" do
    test "sets up the flow, records the run, and releases the spool", %{repo: repo, env: env} do
      assert %{code: 0, out: "", err: ""} = vf(["init"], repo, env)

      assert branches(repo) == ["dev", "main", "master"]

      assert [%{kind: :trace}, %{kind: :flow}, %{kind: :command, data: {:command, command}}] =
               recorded(env)

      assert command.command == ["vf", "init"]
      assert command.exit_code == 0
      refute File.exists?(Path.join(spool_dir(env), "writer.lock"))
    end
  end

  describe "start" do
    test "creates the topic branch and its worktree", %{repo: repo, env: env} do
      init!(repo, env)

      assert %{code: 0, err: ""} = vf(["start", "feature/x"], repo, env)
      assert "feature/x" in branches(repo)
      assert File.dir?(Path.join(repo, ".wt/feature/x"))
    end
  end

  describe "log" do
    test "lists the commits that the topic has and its base does not", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)
      worktree = Path.join(repo, ".wt/feature/x")
      File.write!(Path.join(worktree, "x.txt"), "x\n")
      TestRepo.git!(worktree, ["add", "x.txt"])
      TestRepo.git!(worktree, ["commit", "-q", "-m", "add x"])

      assert %{code: 0, out: out, err: ""} = vf(["log"], worktree, env)
      assert out =~ "feature/x against dev\n"
      assert out =~ "add x\n"
    end

    test "is a read-only command, and it still records its trace", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0} = vf(["log"], Path.join(repo, ".wt/feature/x"), env)

      # init and start each write a trace, a flow event and a command; log writes its trace alone (D2).
      kinds = env |> recorded() |> Enum.map(& &1.kind)
      assert kinds == [:trace, :flow, :command, :trace, :flow, :command, :trace]
    end
  end

  describe "delete" do
    test "removes the merged topic, its worktree and its branch", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0, err: ""} = vf(["delete", "feature/x"], repo, env)
      refute "feature/x" in branches(repo)
      refute File.exists?(Path.join(repo, ".wt/feature/x"))
    end
  end

  describe "rename" do
    test "moves the topic branch and its worktree to the new name", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0, err: ""} = vf(["rename", "feature/x", "feature/y"], repo, env)
      assert "feature/y" in branches(repo)
      refute "feature/x" in branches(repo)
      assert File.dir?(Path.join(repo, ".wt/feature/y"))
      refute File.exists?(Path.join(repo, ".wt/feature/x"))
    end
  end

  describe "promote" do
    test "fast-forwards master to the tip of dev", %{scratch: scratch, repo: repo, env: env} do
      init!(repo, env)

      # dev gets one commit that master lacks, so master can fast-forward to it.
      worktree = Path.join(scratch, "dev")
      TestRepo.git!(repo, ["worktree", "add", "-q", worktree, "dev"])
      File.write!(Path.join(worktree, "d.txt"), "d\n")
      TestRepo.git!(worktree, ["add", "d.txt"])
      TestRepo.git!(worktree, ["commit", "-q", "-m", "add d"])
      dev = TestRepo.git!(repo, ["rev-parse", "dev"])
      refute TestRepo.git!(repo, ["rev-parse", "master"]) == dev

      assert %{code: 0, err: ""} = vf(["promote"], repo, env)
      assert TestRepo.git!(repo, ["rev-parse", "master"]) == dev
    end
  end

  describe "worktree" do
    test "lists each worktree with the branch it has checked out", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0, out: out, err: ""} = vf(["worktree"], repo, env)

      branches =
        for line <- String.split(out, "\n", trim: true), do: line |> String.split() |> List.last()

      assert Enum.sort(branches) == ["feature/x", "main"]
    end
  end

  describe "completion" do
    test "prints the script for each shell from outside a repository, and records nothing", %{
      scratch: scratch,
      env: env
    } do
      outside = Path.join(scratch, "outside")
      File.mkdir_p!(outside)

      for shell <- ~w(bash zsh fish) do
        assert %{code: 0, out: out, err: ""} = vf(["completion", shell], outside, env)
        for command <- Commands.names(), do: assert(out =~ command, command)
      end

      assert recorded(env) == []
    end

    test "a shell that is not known is a usage error, with exit 2", %{repo: repo, env: env} do
      assert %{code: 2, out: "", err: err} = vf(["completion", "tcsh"], repo, env)
      assert err == "vf completion: unknown shell tcsh: use bash, zsh or fish\n"
    end
  end

  describe "a policy warning" do
    test "is printed on standard error by each pipeline command, and the exit code is unchanged",
         %{repo: repo, env: env} do
      # An unknown git config key is an unknown policy key, so every load of the policy warns.
      TestRepo.git!(repo, ["config", "--local", "vf.nosuch", "1"])
      warning = "WARN unknown key nosuch in the git config is ignored\n"
      worktree = Path.join(repo, ".wt/feature/x")

      assert %{code: 0, err: ^warning} = vf(["init"], repo, env)
      assert %{code: 0, err: ^warning} = vf(["start", "feature/x"], repo, env)
      assert %{code: 0, err: ^warning} = vf(["log"], worktree, env)
      assert %{code: 0, err: ^warning} = vf(["delete", "feature/x"], repo, env)
    end
  end

  describe "a spool that cannot be opened" do
    test "exits 75 before the action runs, and the message names the spool", %{
      scratch: scratch,
      env: env,
      repo: repo
    } do
      # A regular file where the state directory should be makes the spool directory impossible.
      File.write!(Path.join(scratch, "blocked"), "")
      state = Path.join([scratch, "blocked", "state"])
      spool = Path.join(state, "spool")
      env = %{env | "VF_STATE_DIR" => state}

      for argv <- [
            ["init"],
            ["start", "feature/x"],
            ["log"],
            ["delete", "feature/x"],
            ["rename", "feature/x", "feature/y"],
            ["promote"],
            ["worktree"],
            ["completion", "bash"]
          ] do
        assert %{code: 75, out: "", err: err} = vf(argv, repo, env)
        assert err == "vf #{hd(argv)}: cannot open the spool at #{spool}: enotdir\n"
      end

      assert branches(repo) == ["main"]
    end

    test "a writer lock held by another writer exits 75, and the message names the lock", %{
      env: env,
      repo: repo
    } do
      File.mkdir_p!(spool_dir(env))
      lock = Path.join(spool_dir(env), "writer.lock")
      File.write!(lock, "")

      assert %{code: 75, out: "", err: err} = vf(["init"], repo, env)

      assert err ==
               "vf init: cannot open the spool at #{spool_dir(env)}: locked by another writer (#{lock})\n"

      assert branches(repo) == ["main"]
    end

    test "a spool written by a newer vf exits 75, and the message names the spool", %{
      env: env,
      repo: repo
    } do
      File.mkdir_p!(spool_dir(env))
      File.write!(Path.join(spool_dir(env), "schema"), "99\n")

      assert %{code: 75, err: err} = vf(["init"], repo, env)

      assert err =~
               "vf init: cannot open the spool at #{spool_dir(env)}: " <>
                 "written by a newer vf (schema 99, this vf supports "

      assert branches(repo) == ["main"]
    end

    test "with no state directory in the environment, it exits 75 and names the variables", %{
      repo: repo
    } do
      assert %{code: 75, out: "", err: err} = vf(["init"], repo, %{})

      assert err ==
               "vf init: no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME\n"
    end

    test "an empty VF_STATE_DIR is unset, so the state directory comes from HOME", %{
      scratch: scratch,
      env: env,
      repo: repo
    } do
      home = Path.join(scratch, "home")
      env = env |> Map.put("VF_STATE_DIR", "") |> Map.put("HOME", home)

      assert %{code: 0} = vf(["init"], repo, env)
      assert File.dir?(Path.join(home, ".local/state/vf/spool"))
    end
  end

  # Runs `vf` through the entry, and returns the exit code with what it printed on each stream.
  # The pipeline writes its output itself, so the streams are captured here.
  defp vf(argv, cwd, env) do
    test = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(test, {:code, Main.run(argv, cwd, env)}) end)
        send(test, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    assert is_integer(code)
    %{code: code, out: stdout, err: stderr}
  end

  defp init!(repo, env) do
    assert %{code: 0} = vf(["init"], repo, env)
  end

  defp start!(repo, env) do
    assert %{code: 0} = vf(["start", "feature/x"], repo, env)
  end

  defp branches(repo) do
    repo
    |> TestRepo.git!(["for-each-ref", "--format=%(refname:short)", "refs/heads"])
    |> String.split("\n")
  end

  defp spool_dir(env), do: Path.join(env["VF_STATE_DIR"], "spool")

  # The events the spool holds, read back through vf_spool.
  defp recorded(env) do
    {:ok, handle} = Spool.open_spool_read_only(%PathEnv{vf_state_dir: env["VF_STATE_DIR"]})
    {:ok, events} = Spool.read_events(handle)
    events
  end
end
