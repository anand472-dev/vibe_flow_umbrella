defmodule Vf.Git.RebaseTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Git.{Backend, TestRepo, Wrapper}

  describe "fetch" do
    test "brings the commits of the remote into its remote-tracking branches, and moves no local branch" do
      source = TestRepo.new()
      dest = TestRepo.tmp_path("vf_git_fetch")
      on_exit(fn -> File.rm_rf!(dest) end)
      assert {:ok, ^dest} = Wrapper.clone(h(Tmp.root()), source, dest)

      TestRepo.write!(source, "more.txt", "more\n")
      TestRepo.git!(source, ["add", "-A"])
      TestRepo.git!(source, ["commit", "-q", "-m", "more"])
      source_tip = TestRepo.oid!(source, "HEAD")
      local_tip = TestRepo.oid!(dest, "HEAD")

      assert :ok = Wrapper.fetch(h(dest), "origin")
      assert {:ok, ^source_tip} = Wrapper.ref_tip(h(dest), "refs/remotes/origin/master")
      assert {:ok, ^local_tip} = Wrapper.ref_tip(h(dest), "HEAD")
    end

    test "a remote that does not exist is a failed git call" do
      root = TestRepo.new()
      TestRepo.git!(root, ["remote", "add", "origin", TestRepo.tmp_path("vf_git_absent_remote")])

      assert {:error, {:failed, code, output}} = Wrapper.fetch(h(root), "origin")
      assert code != 0
      assert output =~ "does not appear to be a git repository" or output =~ "fatal:"
    end
  end

  describe "rebase_start" do
    test "replays the branch onto the upstream, and reports that it finished" do
      root = clean_divergence()
      upstream = TestRepo.oid!(root, "master")
      TestRepo.git!(root, ["checkout", "-q", "topic"])

      assert {:ok, :done} = Wrapper.rebase_start(h(root), "master")
      assert {:ok, %{rebasing?: false, branch: "topic"}} = Wrapper.head(h(root))
      assert TestRepo.oid!(root, "HEAD~1") == upstream
      assert File.exists?(Path.join(root, "other.txt"))
    end

    test "a conflict stops the rebase, and the rebase is in progress" do
      root = diverged()
      TestRepo.git!(root, ["checkout", "-q", "topic"])

      assert {:ok, :stopped} = Wrapper.rebase_start(h(root), "master")
      assert {:ok, %{rebasing?: true}} = Wrapper.head(h(root))
    end

    test "a rebase that git refuses, such as one over a dirty worktree, is git's error and leaves the branch" do
      root = diverged()
      TestRepo.git!(root, ["checkout", "-q", "topic"])
      before = TestRepo.oid!(root, "HEAD")
      TestRepo.write!(root, "README.md", "uncommitted\n")

      assert {:error, {:failed, code, _output}} = Wrapper.rebase_start(h(root), "master")
      assert code != 0
      assert {:ok, %{rebasing?: false}} = Wrapper.head(h(root))
      assert TestRepo.oid!(root, "HEAD") == before
    end

    test "an upstream that does not exist is git's error" do
      root = TestRepo.new()

      assert {:error, {:failed, code, _output}} = Wrapper.rebase_start(h(root), "absent")
      assert code != 0
    end
  end

  describe "rebase_continue" do
    test "finishes a stopped rebase once the conflict is resolved" do
      root = diverged()
      TestRepo.git!(root, ["checkout", "-q", "topic"])
      assert {:ok, :stopped} = Wrapper.rebase_start(h(root), "master")

      TestRepo.write!(root, "README.md", "resolved\n")
      TestRepo.git!(root, ["add", "README.md"])

      assert {:ok, :done} = Wrapper.rebase_continue(h(root))
      assert {:ok, %{rebasing?: false}} = Wrapper.head(h(root))
    end

    test "stays stopped while the conflict is not resolved" do
      root = diverged()
      TestRepo.git!(root, ["checkout", "-q", "topic"])
      assert {:ok, :stopped} = Wrapper.rebase_start(h(root), "master")

      assert {:ok, :stopped} = Wrapper.rebase_continue(h(root))
      assert {:ok, %{rebasing?: true}} = Wrapper.head(h(root))
    end

    test "with no rebase in progress, git's error" do
      root = TestRepo.new()

      assert {:error, {:failed, code, _output}} = Wrapper.rebase_continue(h(root))
      assert code != 0
    end
  end

  describe "rebase_abort" do
    test "undoes a stopped rebase, and the branch is where it was" do
      root = diverged()
      TestRepo.git!(root, ["checkout", "-q", "topic"])
      before = TestRepo.oid!(root, "HEAD")
      assert {:ok, :stopped} = Wrapper.rebase_start(h(root), "master")

      assert :ok = Wrapper.rebase_abort(h(root))
      assert {:ok, %{rebasing?: false, branch: "topic"}} = Wrapper.head(h(root))
      assert TestRepo.oid!(root, "HEAD") == before
    end

    test "with no rebase in progress, git's error" do
      root = TestRepo.new()

      assert {:error, {:failed, code, _output}} = Wrapper.rebase_abort(h(root))
      assert code != 0
    end
  end

  # A repository with `master` and `topic` both changing README.md, so a rebase of topic onto master
  # conflicts. HEAD is left on master.
  defp diverged do
    root = TestRepo.new()
    TestRepo.git!(root, ["branch", "topic"])
    TestRepo.write!(root, "README.md", "master\n")
    TestRepo.git!(root, ["commit", "-q", "-am", "master"])

    TestRepo.git!(root, ["checkout", "-q", "topic"])
    TestRepo.write!(root, "README.md", "topic\n")
    TestRepo.git!(root, ["commit", "-q", "-am", "topic"])
    TestRepo.git!(root, ["checkout", "-q", "master"])
    root
  end

  # A repository where master changes README.md and topic adds another file, so a rebase of topic
  # onto master applies cleanly. HEAD is left on master.
  defp clean_divergence do
    root = TestRepo.new()
    TestRepo.git!(root, ["branch", "topic"])
    TestRepo.write!(root, "README.md", "master\n")
    TestRepo.git!(root, ["commit", "-q", "-am", "master"])

    TestRepo.git!(root, ["checkout", "-q", "topic"])
    TestRepo.write!(root, "other.txt", "other\n")
    TestRepo.git!(root, ["add", "-A"])
    TestRepo.git!(root, ["commit", "-q", "-m", "other"])
    TestRepo.git!(root, ["checkout", "-q", "master"])
    root
  end

  defp h(path), do: Backend.handle(path)
end
