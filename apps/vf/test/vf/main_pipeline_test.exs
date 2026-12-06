defmodule Vf.MainPipelineTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false
  alias Vf.TestRepo.Tmp

  import ExUnit.CaptureIO

  alias Vf.CLI.Commands
  alias Vf.Flow.Init
  alias Vf.Main
  alias Vf.Spool
  alias Vf.Spool.PathEnv
  alias Vf.TestRepo

  # Every run gets its own state directory and config directory under a scratch directory, so no
  # test reads or writes the real state of the machine.
  setup do
    scratch =
      Tmp.dir("vf_main_pipeline_")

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

  describe "clone" do
    test "clones the repository into the directory, runs init in it, and records the run", %{
      scratch: scratch,
      repo: repo,
      env: env
    } do
      assert %{code: 0, out: "", err: ""} = vf(["clone", repo, "cloned"], scratch, env)

      assert branches(Path.join(scratch, "cloned")) == ["dev", "main", "master"]

      assert [%{kind: :trace}, %{kind: :flow}, %{kind: :command, data: {:command, command}}] =
               recorded(env)

      assert command.command == ["vf", "clone", repo, "cloned"]
      assert command.exit_code == 0
    end

    test "a directory that is not empty is refused with exit 2, and nothing is recorded", %{
      scratch: scratch,
      repo: repo,
      env: env
    } do
      File.mkdir_p!(Path.join(scratch, "cloned"))
      File.write!(Path.join([scratch, "cloned", "x.txt"]), "x\n")

      assert %{code: 2, out: "", err: err} = vf(["clone", repo, "cloned"], scratch, env)
      assert err == "vf clone: cloned is not an empty directory: clone needs one\n"
      assert recorded(env) == []
    end

    test "a clone that git fails exits 1 with git's failure, and leaves nothing behind", %{
      scratch: scratch,
      env: env
    } do
      assert %{code: 1, out: "", err: err} =
               vf(["clone", Path.join(scratch, "missing"), "cloned"], scratch, env)

      assert err =~ "vf clone: git could not clone the repository: exit 128: "
      assert err =~ "fatal:"
      refute File.exists?(Path.join(scratch, "cloned"))

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.result == :error
      assert command.exit_code == 1
    end

    test "a missing URL or directory is a usage error, and nothing is recorded", %{
      scratch: scratch,
      repo: repo,
      env: env
    } do
      for argv <- [["clone"], ["clone", repo]] do
        assert %{code: 2, out: "", err: "vf clone: usage: clone URL DIR\n"} =
                 vf(argv, scratch, env)
      end

      assert recorded(env) == []
    end
  end

  describe "git" do
    test "runs git through the wrapper, prints its output, and records the run", %{
      repo: repo,
      env: env
    } do
      assert %{code: 0, out: out, err: ""} = vf(["git", "status"], repo, env)
      assert out =~ "On branch"

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.command == ["vf", "git", "status"]
      assert command.exit_code == 0
    end

    test "a git.backend key for vf git is ignored, so it still uses the wrapper", %{
      repo: repo,
      env: env
    } do
      config = Vf.Config.user_file(env)
      File.mkdir_p!(Path.dirname(config))
      File.write!(config, ~s({"git.backend": "cli", "git.backend.git": "cli"}))

      assert %{code: 0, out: out, err: ""} = vf(["git", "status"], repo, env)
      assert out =~ "On branch"
    end

    test "a git call that exits non-zero exits 2 with git's output, and the failed run is recorded",
         %{repo: repo, env: env} do
      assert %{code: 2, out: "", err: err} =
               vf(["git", "rev-parse", "--verify", "no-such-ref"], repo, env)

      assert err =~ "vf git: git exited with 128: "

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.command == ["vf", "git", "rev-parse", "--verify", "no-such-ref"]
      assert command.result == :error
      assert command.exit_code == 2
    end

    test "push is refused before the spool opens, so nothing runs and nothing is recorded", %{
      repo: repo,
      env: env
    } do
      assert Main.run(["git", "push", "origin", "main"], repo, env) ==
               {2, "", "vf git: not available yet\n"}

      refute File.exists?(spool_dir(env))
      assert recorded(env) == []
    end

    test "push behind a global option is refused before the spool opens, and nothing runs", %{
      repo: repo,
      env: env
    } do
      globals = [["-C", repo], ["-c", "user.name=vf"], ["--git-dir=#{repo}/.git"], ["--no-pager"]]

      for global <- globals do
        assert Main.run(["git" | global] ++ ["push", "origin", "main"], repo, env) ==
                 {2, "", "vf git: not available yet\n"}
      end

      refute File.exists?(spool_dir(env))
      assert recorded(env) == []
    end

    test "status still runs behind a global option, and each run is recorded", %{
      repo: repo,
      env: env
    } do
      globals = [["-C", repo], ["-c", "user.name=vf"], ["--no-pager"]]

      for global <- globals do
        assert %{code: 0, out: out, err: ""} = vf(["git" | global] ++ ["status"], repo, env)
        assert out =~ "On branch"
      end

      assert Enum.count(recorded(env), &(&1.kind == :command)) == length(globals)
    end

    test "no argument is a usage error, and nothing is recorded", %{repo: repo, env: env} do
      assert %{code: 2, out: "", err: "vf git: usage: git ARG...\n"} = vf(["git"], repo, env)
      assert recorded(env) == []
    end
  end

  describe "push and finish" do
    test "are refused without opening the spool, and change nothing", %{repo: repo, env: env} do
      for command <- ~w(push finish) do
        assert Main.run([command], repo, env) == {2, "", "vf #{command}: not available yet\n"}
      end

      refute File.exists?(spool_dir(env))
      assert branches(repo) == ["main"]
    end
  end

  describe "start" do
    test "creates the topic branch and its worktree", %{repo: repo, env: env} do
      init!(repo, env)

      assert %{code: 0, err: ""} = vf(["start", "feature/x"], repo, env)
      assert "feature/x" in branches(repo)
      assert File.dir?(Path.join(repo, ".wt/feature/x"))
    end

    test "with VF_CD set, it writes the new worktree's path into the file that VF_CD names", %{
      repo: repo,
      env: env,
      scratch: scratch
    } do
      init!(repo, env)
      cd = Path.join(scratch, "cd")
      File.write!(cd, "")

      assert %{code: 0, err: ""} = vf(["start", "feature/x"], repo, Map.put(env, "VF_CD", cd))
      assert File.read!(cd) == Path.join(real(repo), ".wt/feature/x")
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

    test "is a read-only command, and it writes no batch", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0} = vf(["log"], Path.join(repo, ".wt/feature/x"), env)

      # init and start each write a trace, a flow event and a command; log writes no batch.
      kinds = env |> recorded() |> Enum.map(& &1.kind)
      assert kinds == [:trace, :flow, :command, :trace, :flow, :command]
    end
  end

  describe "status" do
    test "prints the branch model of the flow, and records nothing", %{repo: repo, env: env} do
      init!(repo, env)
      start!(repo, env)

      assert %{code: 0, out: out, err: ""} = vf(["status"], repo, env)

      assert out == """
             BRANCH     TYPE     PARENT  BASE  WORKTREE
             master     base     -       -     -
             dev        base     master  -     -
             feature/x  feature  dev     dev   .wt/feature/x
             """

      # init and start each write a trace, a flow event and a command; status writes no batch.
      kinds = env |> recorded() |> Enum.map(& &1.kind)
      assert kinds == [:trace, :flow, :command, :trace, :flow, :command]
    end

    test "a repository that vf init has not set up is refused with exit 2, and nothing is recorded",
         %{repo: repo, env: env} do
      assert %{code: 2, out: "", err: err} = vf(["status"], repo, env)
      assert err == "vf status: the repository is not initialized: run init first\n"
      assert recorded(env) == []
    end

    test "takes no arguments, and outside a repository it is not in one", %{
      scratch: scratch,
      repo: repo,
      env: env
    } do
      init!(repo, env)
      assert %{code: 2, out: "", err: err} = vf(["status", "x"], repo, env)
      assert err == "vf status: status takes no arguments\n"

      outside = Path.join(scratch, "outside")
      File.mkdir_p!(outside)
      assert %{code: 2, out: "", err: err} = vf(["status"], outside, env)
      assert err == "vf status: not in a git repository\n"
    end
  end

  describe "tag" do
    test "tag --check passes on a consistent umbrella, prints the report, and records nothing", %{
      repo: repo,
      env: env
    } do
      umbrella!(repo, "[{:vf_git, path: \"../vf_git\"}]")

      assert %{code: 0, out: out, err: ""} = vf(["tag", "--check"], repo, env)
      assert out =~ "PASS versions: all apps have a plain version in their mix.exs\n"
      assert out =~ "PASS dependencies: path dependencies agree with the versions\n"
      assert recorded(env) == []
    end

    test "tag --check fails on a mismatched umbrella: exit 1, the report on stdout, and nothing recorded",
         %{repo: repo, env: env} do
      umbrella!(repo, "[{:vf_git, \"0.0.9\", path: \"../vf_git\"}]")

      assert %{code: 1, out: out, err: ""} = vf(["tag", "--check"], repo, env)
      assert out =~ "FAIL dependencies: vf_cli depends on vf_git at 0.0.9, but vf_git is 0.1.0\n"
      assert recorded(env) == []
    end

    test "tag with no argument creates the tags, prints one line for each app, and records a command",
         %{repo: repo, env: env} do
      umbrella!(repo, "[{:vf_git, path: \"../vf_git\"}]")

      assert %{code: 0, out: out, err: ""} = vf(["tag"], repo, env)
      assert out == "created vf_cli-v0.1.0\ncreated vf_git-v0.1.0\n"
      assert TestRepo.git!(repo, ["tag", "--list"]) == "vf_cli-v0.1.0\nvf_git-v0.1.0"

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.result == :pass
      assert command.exit_code == 0
    end

    test "tag with any argument but --check is refused with exit 2, and writes nothing",
         %{repo: repo, env: env} do
      umbrella!(repo, "[{:vf_git, path: \"../vf_git\"}]")

      # The refusal is answered by the entry, so it is the triple of run/3, and no pipeline runs.
      for argv <- [["tag", "vf_cli-v0.1.0"], ["tag", "--check", "extra"]] do
        assert Main.run(argv, repo, env) == {2, "", "vf tag: usage: tag [--check]\n"}
      end

      refute File.exists?(spool_dir(env))
      assert TestRepo.git!(repo, ["tag", "--list"]) == ""
      assert recorded(env) == []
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

  describe "add" do
    test "stages the path, and records the run", %{repo: repo, env: env} do
      File.write!(Path.join(repo, "new.txt"), "new\n")

      assert %{code: 0, out: "", err: ""} = vf(["add", "new.txt"], repo, env)
      assert staged(repo) == ["new.txt"]

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.command == ["vf", "add", "new.txt"]
      assert command.exit_code == 0
    end

    test "a path that git cannot stage exits 2, and the failed run is recorded", %{
      repo: repo,
      env: env
    } do
      assert %{code: 2, out: "", err: err} = vf(["add", "missing.txt"], repo, env)

      assert err =~
               "vf add: git could not stage the paths: exit 128: fatal: pathspec 'missing.txt'"

      assert staged(repo) == []

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.result == :error
      assert command.exit_code == 2
    end

    test "no path is a usage error, and nothing is recorded", %{repo: repo, env: env} do
      assert %{code: 2, out: "", err: "vf add: usage: add PATH...\n"} = vf(["add"], repo, env)
      assert recorded(env) == []
    end
  end

  describe "unstage" do
    test "takes the path out of the index, keeps the file, and records the run", %{
      repo: repo,
      env: env
    } do
      File.write!(Path.join(repo, "new.txt"), "new\n")
      TestRepo.git!(repo, ["add", "new.txt"])

      assert %{code: 0, out: "", err: ""} = vf(["unstage", "new.txt"], repo, env)
      assert staged(repo) == []
      assert File.read!(Path.join(repo, "new.txt")) == "new\n"

      assert [%{kind: :trace}, %{kind: :command, data: {:command, command}}] = recorded(env)
      assert command.command == ["vf", "unstage", "new.txt"]
    end

    test "no path is a usage error, and nothing is recorded", %{repo: repo, env: env} do
      assert %{code: 2, err: "vf unstage: usage: unstage PATH...\n"} = vf(["unstage"], repo, env)
      assert recorded(env) == []
    end
  end

  describe "debug event" do
    test "records the debug event, then the command, and prints the run's id", %{
      repo: repo,
      env: env
    } do
      assert %{code: 0, out: out, err: ""} =
               vf(["debug", "event", "--data", ~s({"step":"a"})], repo, env)

      assert [
               %{kind: :trace},
               %{kind: :debug, data: {:debug, debug}},
               %{kind: :command, id: id, data: {:command, command}}
             ] = recorded(env)

      assert debug.fields == %{"step" => "a"}
      assert command.command == ["vf", "debug", "event", "--data", "<redacted>"]
      assert out == id <> "\n"
    end

    test "runs outside a repository, and its command has no repository", %{
      scratch: scratch,
      env: env
    } do
      outside = Path.join(scratch, "outside")
      File.mkdir_p!(outside)

      assert %{code: 0} = vf(["debug", "event", "--data", "{}"], outside, env)

      assert [%{kind: :trace}, %{kind: :debug}, %{kind: :command, repo: nil}] = recorded(env)
    end

    test "bad input is a usage error with exit 2, and nothing is recorded", %{
      repo: repo,
      env: env
    } do
      for argv <- [
            ["debug", "event"],
            ["debug", "event", "--data", "[1]"],
            ["debug", "event", "--data", "not json"]
          ] do
        assert %{code: 2, out: "", err: "vf debug event: " <> _reason} = vf(argv, repo, env)
      end

      assert recorded(env) == []
    end
  end

  describe "policy list and policy get" do
    test "list prints each key with its value, and a read writes no batch", %{
      repo: repo,
      env: env
    } do
      assert %{code: 0, out: out, err: ""} = vf(["policy", "list"], repo, env)
      assert out =~ ~r/^commit\.max_lines +3000$/m

      assert recorded(env) == []
    end

    test "get prints the value and the layer that set it, and a read writes no batch", %{
      repo: repo,
      env: env
    } do
      assert %{code: 0, out: "3000 (default)\n", err: ""} =
               vf(["policy", "get", "commit.max_lines"], repo, env)

      assert recorded(env) == []
    end

    test "a key that is not a policy key is refused with exit 2, and nothing is recorded", %{
      repo: repo,
      env: env
    } do
      assert %{code: 2, out: "", err: "vf policy get: unknown key commit.bogus\n"} =
               vf(["policy", "get", "commit.bogus"], repo, env)

      assert recorded(env) == []
    end

    test "set, add and unset write the user file, and nothing is opened or recorded", %{
      repo: repo,
      env: env
    } do
      TestRepo.git!(repo, ["config", "--local", "vf.namespace", "vf"])

      assert Main.run(["policy", "set", "commit.max_lines", "5000"], repo, env) == {0, "", ""}

      assert %{code: 0, out: "5000 (user)\n", err: ""} =
               vf(["policy", "get", "commit.max_lines"], repo, env)

      assert Main.run(["policy", "add", "commit.size_exclude", ".lock$"], repo, env) ==
               {0, "", ""}

      assert Main.run(["policy", "unset", "commit.max_lines"], repo, env) == {0, "", ""}

      refute File.exists?(spool_dir(env))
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
    test "a state-changing action exits 75 before it runs, and the message names the spool", %{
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
            ["delete", "feature/x"],
            ["rename", "feature/x", "feature/y"],
            ["promote"],
            ["add", "feature/x"],
            ["unstage", "feature/x"],
            ["clone", "source", "cloned"],
            ["git", "status"],
            ["debug", "event", "--data", "{}"]
          ] do
        assert %{code: 75, out: "", err: err} = vf(argv, repo, env)
        assert err == "vf #{hd(argv)}: cannot open the spool at #{spool}: enotdir\n"
      end

      assert branches(repo) == ["main"]
    end

    test "a read-only action runs even when the state directory cannot be opened", %{
      scratch: scratch,
      env: env,
      repo: repo
    } do
      File.write!(Path.join(scratch, "blocked"), "")
      env = %{env | "VF_STATE_DIR" => Path.join([scratch, "blocked", "state"])}

      assert %{code: 0, out: "3000 (default)\n", err: ""} =
               vf(["policy", "get", "commit.max_lines"], repo, env)

      assert %{code: 0, err: ""} = vf(["policy", "list"], repo, env)
      assert %{code: 0, out: out, err: ""} = vf(["worktree"], repo, env)
      assert out =~ "main"
      assert %{code: 0, err: ""} = vf(["completion", "bash"], repo, env)
    end

    test "a read-only action exits 0 with no state directory set", %{repo: repo} do
      assert %{code: 0, out: "3000 (default)\n", err: ""} =
               vf(["policy", "get", "commit.max_lines"], repo, %{})

      assert %{code: 0, err: ""} = vf(["completion", "bash"], repo, %{})
    end

    test "a writer lock held by another writer exits 75, and the message names the lock", %{
      env: env,
      repo: repo
    } do
      File.mkdir_p!(spool_dir(env))
      lock = Path.join(spool_dir(env), "writer.lock")
      File.write!(lock, "")

      assert %{code: 75, out: "", err: err} = vf(["init"], repo, env)

      message =
        "the writer lock #{lock} is held, so another vf run may be using the spool; " <>
          "once no vf run is active, remove that file by hand with: rm '#{lock}'"

      assert err == "vf init: cannot open the spool at #{spool_dir(env)}: #{message}\n"

      assert branches(repo) == ["main"]
    end

    test "the lock message is one stderr line that quotes the remove command", %{
      scratch: scratch,
      env: env,
      repo: repo
    } do
      env = Map.put(env, "VF_STATE_DIR", Path.join(scratch, "state it's"))
      File.mkdir_p!(spool_dir(env))
      lock = Path.join(spool_dir(env), "writer.lock")
      File.write!(lock, "")

      assert %{code: 75, out: "", err: err} = vf(["init"], repo, env)

      assert [line] = String.split(err, "\n", trim: true)
      assert err == line <> "\n"
      assert line =~ lock
      assert line =~ "another vf run may be using the spool"
      assert line =~ "rm '" <> String.replace(lock, "'", ~S('\'')) <> "'"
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

  describe "the actor of a run" do
    # The terminal is given, so the result does not depend on the terminal that runs the tests.
    test "a terminal with no CI variable is a human", %{repo: repo, env: env} do
      assert run_as(Init, ["init"], repo, env, stdin_is_tty: true) == 0

      assert [%{actor: %{kind: :human, interactive: true, detected_by: ["tty"]}} | _] =
               recorded(env)
    end

    test "no terminal and no CI variable is unknown", %{repo: repo, env: env} do
      assert run_as(Init, ["init"], repo, env, stdin_is_tty: false) == 0

      assert [%{actor: %{kind: :unknown, interactive: false, detected_by: []}} | _] =
               recorded(env)
    end

    test "a CI variable makes the run a CI job, whatever the terminal", %{repo: repo, env: env} do
      assert %{code: 0} = vf(["init"], repo, Map.put(env, "CI", "true"))
      assert [%{actor: %{kind: :ci, detected_by: ["env:CI"]}} | _] = recorded(env)
    end
  end

  # Runs an action through the entry with the terminal state the test gives, and returns the exit code.
  defp run_as(action, argv, repo, env, opts) do
    test = self()

    capture_io(:stderr, fn ->
      capture_io(fn -> send(test, {:code, Main.run_pipeline(action, argv, repo, env, opts)}) end)
    end)

    assert_received {:code, code}
    code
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

  # A committed Mix umbrella of two apps. `vf_cli` depends on `vf_git` with the given dependency term,
  # so the term decides whether the tag check passes. `vf_git` is at version 0.1.0.
  defp umbrella!(repo, dependency) do
    write = fn relative, text ->
      path = Path.join(repo, relative)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, text)
    end

    write.("mix.exs", """
    defmodule Umbrella.MixProject do
      use Mix.Project

      def project, do: [apps_path: "apps", version: "0.1.0", deps: []]
    end
    """)

    write.("mix.lock", "%{}\n")

    write.("apps/vf_git/mix.exs", app_mix("vf_git", "[]"))
    write.("apps/vf_cli/mix.exs", app_mix("vf_cli", dependency))

    TestRepo.git!(repo, ["add", "--all"])
    TestRepo.git!(repo, ["commit", "-q", "-m", "umbrella"])
  end

  # The dependencies are read from `defp deps`, as Mix projects write them.
  defp app_mix(app, deps) do
    """
    defmodule #{Macro.camelize(app)}.MixProject do
      use Mix.Project

      def project do
        [app: :#{app}, version: "0.1.0", deps: deps()]
      end

      defp deps do
        #{deps}
      end
    end
    """
  end

  defp init!(repo, env) do
    assert %{code: 0} = vf(["init"], repo, env)
  end

  defp start!(repo, env) do
    assert %{code: 0} = vf(["start", "feature/x"], repo, env)
  end

  # The directory with its symbolic links resolved, as git reports the root of a repository.
  defp real(dir) do
    {out, 0} = System.cmd("pwd", ["-P"], cd: dir)
    String.trim(out)
  end

  defp branches(repo) do
    repo
    |> TestRepo.git!(["for-each-ref", "--format=%(refname:short)", "refs/heads"])
    |> String.split("\n")
  end

  defp staged(repo) do
    repo |> TestRepo.git!(["diff", "--cached", "--name-only"]) |> String.split("\n", trim: true)
  end

  defp spool_dir(env), do: Path.join(env["VF_STATE_DIR"], "spool")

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
end
