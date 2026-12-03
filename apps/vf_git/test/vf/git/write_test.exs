defmodule Vf.Git.WriteTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Git.{Backend, TestRepo, Wrapper}

  describe "clone" do
    test "clones a local repository into the destination, which is returned" do
      source = TestRepo.new()
      dest = TestRepo.tmp_path("vf_git_clone")
      on_exit(fn -> File.rm_rf!(dest) end)

      assert {:ok, ^dest} = Wrapper.clone(h(Tmp.root()), source, dest)
      assert File.dir?(Path.join(dest, ".git"))
      assert TestRepo.oid!(dest, "HEAD") == TestRepo.oid!(source, "HEAD")
    end

    test "a source that does not exist is a failed git call, and the destination is not made" do
      dest = TestRepo.tmp_path("vf_git_clone_missing")
      on_exit(fn -> File.rm_rf!(dest) end)

      assert {:error, {:failed, code, output}} =
               Wrapper.clone(h(Tmp.root()), TestRepo.tmp_path("vf_git_absent"), dest)

      assert code != 0
      assert output =~ "fatal:"
      refute File.exists?(dest)
    end
  end

  describe "switch" do
    test "makes an existing local branch the checked-out one" do
      root = TestRepo.new()
      TestRepo.git!(root, ["branch", "feature"])

      assert :ok = Wrapper.switch(h(root), "feature")
      assert {:ok, %{branch: "feature"}} = Wrapper.head(h(root))
    end

    test "creates the local branch of a remote-tracking branch, and tracks it" do
      source = TestRepo.new()
      TestRepo.git!(source, ["branch", "dev"])
      dest = TestRepo.tmp_path("vf_git_switch")
      on_exit(fn -> File.rm_rf!(dest) end)
      assert {:ok, ^dest} = Wrapper.clone(h(Tmp.root()), source, dest)

      assert :ok = Wrapper.switch(h(dest), "dev")
      assert {:ok, %{branch: "dev"}} = Wrapper.head(h(dest))
    end

    test "a branch that does not exist is a failed git call" do
      root = TestRepo.new()

      assert {:error, {:failed, code, _output}} = Wrapper.switch(h(root), "absent")
      assert code != 0
    end
  end

  describe "init" do
    test "creates a repository whose HEAD names the given branch" do
      root = TestRepo.tmp_path("vf_git_init")
      on_exit(fn -> File.rm_rf!(root) end)

      assert :ok = Wrapper.init(h(root), "trunk")
      assert File.read!(Path.join([root, ".git", "HEAD"])) == "ref: refs/heads/trunk\n"
    end

    test "a directory under a regular file cannot be created, so init is an error" do
      file = TestRepo.tmp_path("vf_git_file")
      on_exit(fn -> File.rm_rf!(file) end)
      File.write!(file, "")

      assert {:error, _reason} = Wrapper.init(h(Path.join(file, "repo")), "master")
    end
  end

  describe "add, unstage and commit" do
    test "add then commit records the staged file" do
      root = TestRepo.new()
      TestRepo.write!(root, "notes.txt", "staged\n")

      assert :ok = Wrapper.add(h(root), ["notes.txt"])
      assert {:ok, commit} = Wrapper.commit(h(root), "add notes", false)
      assert {:ok, ^commit} = Wrapper.ref_tip(h(root), "HEAD")
      assert {:ok, "staged"} = Wrapper.show_file(h(root), "HEAD", "notes.txt")
    end

    test "unstage removes a staged file from the next commit and leaves the working tree alone" do
      root = TestRepo.new()
      TestRepo.write!(root, "notes.txt", "draft\n")
      assert :ok = Wrapper.add(h(root), ["notes.txt"])

      assert :ok = Wrapper.unstage(h(root), ["notes.txt"])
      assert {:error, _reason} = Wrapper.commit(h(root), "nothing staged", false)
      assert File.read!(Path.join(root, "notes.txt")) == "draft\n"
    end

    test "add of a path that does not exist is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.add(h(root), ["missing.txt"])
    end

    test "commit with nothing staged is an error" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")

      assert {:error, _reason} = Wrapper.commit(h(root), "nothing", false)
      assert TestRepo.oid!(root, "HEAD") == head
    end

    test "commit with allow_empty true returns the id of the new HEAD" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")

      assert {:ok, commit} = Wrapper.commit(h(root), "empty", true)
      assert commit != head
      assert {:ok, ^commit} = Wrapper.ref_tip(h(root), "HEAD")
    end
  end

  describe "detach" do
    test "detach moves HEAD off the branch onto the given commit" do
      root = TestRepo.new()
      first = TestRepo.oid!(root, "HEAD")
      TestRepo.commit!(root, "second")

      assert :ok = Wrapper.detach(h(root), first)
      assert {:ok, %{branch: nil}} = Wrapper.head(h(root))
      assert {:ok, ^first} = Wrapper.ref_tip(h(root), "HEAD")
    end
  end

  describe "cherry_pick" do
    test "applies a commit onto HEAD, and the copy has the same patch id" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "-b", "feature"])
      original = commit_file(root, "feature.txt", "feature\n", "feature")
      TestRepo.git!(root, ["checkout", "-q", "master"])
      commit_file(root, "other.txt", "other\n", "other")

      assert {:ok, picked} = Wrapper.cherry_pick(h(root), original)
      assert picked != original
      assert {:ok, ^picked} = Wrapper.ref_tip(h(root), "HEAD")
      assert {:ok, id} = Wrapper.patch_id(h(root), original)
      assert id =~ ~r/^[0-9a-f]{40}$/
      assert {:ok, ^id} = Wrapper.patch_id(h(root), picked)
    end

    test "a conflicting cherry-pick is an error" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "-b", "feature"])
      feature = commit_file(root, "README.md", "feature\n", "feature")
      TestRepo.git!(root, ["checkout", "-q", "master"])
      commit_file(root, "README.md", "master\n", "master")

      assert {:error, _reason} = Wrapper.cherry_pick(h(root), feature)

      # The conflict is aborted, so no pick is left in progress.
      refute File.exists?(Path.join([root, ".git", "CHERRY_PICK_HEAD"]))
    end
  end

  defp h(path), do: Backend.handle(path)

  # Writes a file in a new commit on the current branch, and returns the commit id.
  defp commit_file(root, name, content, message) do
    TestRepo.write!(root, name, content)
    TestRepo.git!(root, ["add", name])
    TestRepo.git!(root, ["commit", "-q", "-m", message])
    TestRepo.oid!(root, "HEAD")
  end
end
