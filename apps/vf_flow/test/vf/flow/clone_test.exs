defmodule Vf.Flow.CloneTest do
  # Not async: capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Flow.{Clone, TestRepo}
  alias Vf.Git.Wrapper
  alias Vf.Pipeline.Cx
  alias Vf.Schema.UUID

  setup do
    scratch = TestRepo.scratch()
    %{scratch: scratch, source: TestRepo.plain(TestRepo.fresh(scratch, "source"))}
  end

  defp cx(scratch, argv, values \\ %{}) do
    %Cx{
      event_id: UUID.v7(),
      argv: argv,
      cwd: scratch,
      env: %{},
      policy: TestRepo.policy(values)
    }
  end

  defp branches(dir) do
    dir
    |> Vf.TestRepo.git!(["for-each-ref", "--format=%(refname:short)", "refs/heads"])
    |> String.split("\n")
  end

  # Makes the branch `name` on `source`, with one commit whose tree holds a `.git` entry. Git refuses to
  # check out a path that is named `.git`, so a checkout of that branch fails. The clone of the default
  # branch does not touch it, so the clone succeeds.
  defp dot_git_branch(source, name) do
    script =
      ~S{blob=$(echo x | git hash-object -w --stdin) && tree=$(printf '100644 blob %s\t.git\n' "$blob" | git mktree) && commit=$(git commit-tree "$tree" -p HEAD -m "a .git entry") && git update-ref refs/heads/} <>
        name <> ~S{ "$commit"}

    assert {_out, 0} = System.cmd("sh", ["-c", script], cd: source, stderr_to_stdout: true)
  end

  describe "preflight" do
    test "a missing or extra argument is a usage error" do
      for argv <- [["clone"], ["clone", "url"], ["clone", "url", "dir", "extra"]] do
        assert Clone.preflight(cx(TestRepo.scratch(), argv)) ==
                 {:error, {:usage, "usage: clone URL DIR"}}
      end
    end

    test "a directory that is absent, or empty, is accepted", %{scratch: scratch} do
      empty = Path.join(scratch, "empty")
      File.mkdir_p!(empty)

      for dir <- ["absent", "empty"] do
        assert {:ok, %Cx{}} = Clone.preflight(cx(scratch, ["clone", "url", dir]))
      end
    end

    test "a directory with anything in it is refused, with exit 2's refusal", %{scratch: scratch} do
      File.mkdir_p!(Path.join(scratch, "full"))
      File.write!(Path.join([scratch, "full", "file.txt"]), "x\n")

      assert Clone.preflight(cx(scratch, ["clone", "url", "full"])) ==
               {:error, {:refused, "full is not an empty directory: clone needs one"}}
    end

    test "a file where the directory should be is refused too", %{scratch: scratch} do
      File.write!(Path.join(scratch, "file"), "x\n")

      assert {:error, {:refused, _message}} =
               Clone.preflight(cx(scratch, ["clone", "url", "file"]))
    end
  end

  describe "through the pipeline" do
    test "the run clones, runs init, and records the new repository", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")

      assert %{code: 0, out: "", err: ""} =
               TestRepo.run(Clone, ["clone", source, "cloned"], scratch)

      assert TestRepo.tip(dest, "dev") == TestRepo.tip(dest, "master")

      assert [%{kind: :trace}, %{kind: :flow}, %{kind: :command} = command] =
               TestRepo.last_batch()

      assert command.repo =~ ~r/^r:/
      assert command.backend == :wrapper
    end
  end

  # Makes `name` a local bare repository, a copy of `source` with its branches, so that its HEAD names the
  # branch `source` is on. The clone of it is the remote of these tests.
  defp bare_remote(scratch, source, name) do
    Vf.TestRepo.git!(scratch, ["clone", "--bare", "-q", source, name])
    Path.join(scratch, name)
  end

  describe "the checkout of dev" do
    test "init starts master at the remote's default branch, and dev keeps its own tip", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")
      Vf.TestRepo.git!(source, ["branch", "dev"])
      TestRepo.commit_on(source, "dev", "work on dev")
      remote = bare_remote(scratch, source, "remote.git")

      assert %{code: 0} = TestRepo.run(Clone, ["clone", remote, "cloned"], scratch)

      assert {:ok, %{branch: "dev"}} = Wrapper.head(TestRepo.handle(dest))
      assert TestRepo.tip(dest, "master") == TestRepo.tip(source, "main")
      refute TestRepo.tip(dest, "master") == TestRepo.tip(dest, "dev")
      assert TestRepo.tip(dest, "dev") == TestRepo.tip(source, "dev")
    end

    test "init starts master at the remote's default branch when dev is behind it", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")
      Vf.TestRepo.git!(source, ["branch", "dev"])
      TestRepo.commit_on(source, "main", "work on main, not on dev")
      remote = bare_remote(scratch, source, "remote.git")

      assert %{code: 0} = TestRepo.run(Clone, ["clone", remote, "cloned"], scratch)

      assert {:ok, %{branch: "dev"}} = Wrapper.head(TestRepo.handle(dest))
      assert TestRepo.tip(dest, "master") == TestRepo.tip(source, "main")
      refute TestRepo.tip(dest, "master") == TestRepo.tip(dest, "dev")
      assert TestRepo.tip(dest, "dev") == TestRepo.tip(source, "dev")
    end

    test "a remote with dev is checked out, and init runs on it", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")
      Vf.TestRepo.git!(source, ["branch", "dev"])
      TestRepo.commit_on(source, "dev", "work on dev")

      assert {:ok, :pass, _out} = Clone.act(cx(scratch, ["clone", source, "cloned"]))

      assert {:ok, %{branch: "dev"}} = Wrapper.head(TestRepo.handle(dest))
      assert TestRepo.tip(dest, "dev") == TestRepo.tip(source, "dev")
      assert TestRepo.model(dest).initialized
    end

    test "a remote without dev stays on its default branch, and init runs on it", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")

      assert {:ok, :pass, _out} = Clone.act(cx(scratch, ["clone", source, "cloned"]))

      assert {:ok, %{branch: "main"}} = Wrapper.head(TestRepo.handle(dest))
      assert TestRepo.model(dest).initialized
    end

    test "a checkout that git refuses exits 2, keeps the clone, and names the directory", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")
      dot_git_branch(source, "dev")

      assert %{code: 2, out: "", err: err} =
               TestRepo.run(Clone, ["clone", source, "cloned"], scratch)

      assert err =~ "vf clone: the clone stays in cloned, but dev could not be checked out: exit "
      assert err =~ "invalid path '.git'"
      assert File.dir?(Path.join(dest, ".git"))
      assert {:ok, %{branch: "main"}} = Wrapper.head(TestRepo.handle(dest))
    end
  end

  describe "a failed init" do
    test "exits 2, keeps the clone, and names the directory", %{scratch: scratch, source: source} do
      dest = Path.join(scratch, "cloned")

      # The default branch is dev/x, so the clone holds refs/heads/dev/x. Init cannot create refs/heads/dev
      # beside it, a directory and a branch of the same name, and the create fails.
      Vf.TestRepo.git!(source, ["branch", "-m", "main", "dev/x"])

      assert %{code: 2, out: "", err: err} =
               TestRepo.run(Clone, ["clone", source, "cloned"], scratch)

      assert err =~ "vf clone: the clone stays in cloned: "
      assert err =~ "refs/heads/dev"
      assert File.dir?(Path.join(dest, ".git"))
      assert {:ok, %{branch: "dev/x"}} = Wrapper.head(TestRepo.handle(dest))
    end
  end

  describe "act" do
    test "clones the repository into the directory, and runs init in it", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")

      assert {:ok, :pass, out} = Clone.act(cx(scratch, ["clone", source, "cloned"]))

      assert Enum.sort(branches(dest)) == ["dev", "main", "master"]
      assert TestRepo.tip(dest, "dev") == TestRepo.tip(dest, "master")
      assert %{repo: %{root: ^dest}, argv: ["clone", ^source, "cloned"]} = out
      assert [%{kind: :flow}] = out.emitted
    end

    test "an empty directory that is already there is cloned into", %{
      scratch: scratch,
      source: source
    } do
      dest = Path.join(scratch, "cloned")
      File.mkdir_p!(dest)

      assert {:ok, :pass, _out} = Clone.act(cx(scratch, ["clone", source, "cloned"]))
      assert TestRepo.tip(dest, "master") != nil
    end

    test "a clone that git fails exits 1, names the failure on standard error, and leaves nothing",
         %{scratch: scratch} do
      dest = Path.join(scratch, "cloned")

      stderr =
        capture_io(:stderr, fn ->
          send(self(), {:act, Clone.act(cx(scratch, ["clone", "absent", "cloned"]))})
        end)

      assert_received {:act, {:ok, {:error, :clone}, _out}}
      assert stderr =~ "vf clone: git could not clone the repository: exit 128: "
      assert stderr =~ "fatal:"
      refute File.exists?(dest)
    end

    test "a clone that fails into an empty directory leaves that directory empty", %{
      scratch: scratch
    } do
      dest = Path.join(scratch, "cloned")
      File.mkdir_p!(dest)

      capture_io(:stderr, fn ->
        assert {:ok, {:error, :clone}, _out} =
                 Clone.act(cx(scratch, ["clone", "absent", "cloned"]))
      end)

      assert File.ls!(dest) == []
    end

    test "a backend that refuses the clone is the run's error, and nothing is made", %{
      scratch: scratch,
      source: source
    } do
      values = %{"git.backend" => {:str, "cli"}}

      assert Clone.act(cx(scratch, ["clone", source, "cloned"], values)) ==
               {:error, {:not_available, "the cli git backend is not built in this build"}}

      refute File.exists?(Path.join(scratch, "cloned"))
    end
  end
end
