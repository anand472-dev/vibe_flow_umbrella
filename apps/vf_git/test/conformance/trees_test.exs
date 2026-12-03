defmodule Vf.Git.Conformance.TreesTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{TestRepo, Wrapper}

  # The names in the tree of a commit or a tree, sorted.
  defp names(root, object) do
    root |> TestRepo.git!(["ls-tree", "-r", "--name-only", object]) |> String.split("\n", trim: true)
  end

  describe "GT-9 commit_index/3" do
    test "commits the index on the parent, and moves no ref" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")
      TestRepo.write!(root, "staged.txt", "staged\n")
      TestRepo.git!(root, ["add", "staged.txt"])
      TestRepo.write!(root, "unstaged.txt", "unstaged\n")

      assert {:ok, commit} = Wrapper.commit_index(TestRepo.handle(root), head, "vf: index")

      assert TestRepo.oid!(root, "#{commit}^") == head
      assert TestRepo.git!(root, ["log", "-1", "--format=%s", commit]) == "vf: index\n"
      assert names(root, commit) == ["README.md", "staged.txt"]
      assert TestRepo.oid!(root, "HEAD") == head
    end

    test "a nil parent makes a root commit" do
      root = TestRepo.new()

      assert {:ok, commit} = Wrapper.commit_index(TestRepo.handle(root), nil, "vf: root")

      assert TestRepo.git!(root, ["rev-list", "--parents", "-n", "1", commit]) == "#{commit}\n"
    end

    test "an unknown parent is a failed call" do
      root = TestRepo.new()
      missing = "0123456789abcdef0123456789abcdef01234567"

      assert {:error, {:failed, code, _output}} = Wrapper.commit_index(TestRepo.handle(root), missing, "vf: bad")
      assert code != 0
    end
  end

  describe "GT-12 index_tree/1" do
    test "is the tree of the index, as git write-tree records it" do
      root = TestRepo.new()
      TestRepo.write!(root, "staged.txt", "staged\n")
      TestRepo.git!(root, ["add", "staged.txt"])
      TestRepo.write!(root, "unstaged.txt", "unstaged\n")

      assert {:ok, tree} = Wrapper.index_tree(TestRepo.handle(root))

      assert tree == root |> TestRepo.git!(["write-tree"]) |> String.trim()
      assert names(root, tree) == ["README.md", "staged.txt"]
    end

    test "outside a repository is a failed call" do
      dir = TestRepo.not_a_repo!()

      assert {:error, {:failed, 128, _output}} = Wrapper.index_tree(TestRepo.handle(dir))
    end
  end

  describe "GT-13 worktree_tree/2" do
    test "holds every path of the working tree, and leaves the real index as it was" do
      root = TestRepo.new()
      TestRepo.write!(root, "staged.txt", "staged\n")
      TestRepo.git!(root, ["add", "staged.txt"])
      TestRepo.write!(root, "unstaged.txt", "unstaged\n")
      index_before = TestRepo.git!(root, ["ls-files", "--stage"])

      assert {:ok, tree} = Wrapper.worktree_tree(TestRepo.handle(root), TestRepo.scratch_path())

      assert names(root, tree) == ["README.md", "staged.txt", "unstaged.txt"]
      assert TestRepo.git!(root, ["ls-files", "--stage"]) == index_before
      assert TestRepo.git!(root, ["ls-files", "--others", "--exclude-standard"]) == "unstaged.txt\n"
    end

    test "a repository with no index yet starts the scratch index empty, whatever the scratch holds" do
      root = TestRepo.init()
      TestRepo.write!(root, "a.txt", "a\n")
      scratch = TestRepo.scratch_path()
      File.write!(scratch, "not an index")

      assert {:ok, tree} = Wrapper.worktree_tree(TestRepo.handle(root), scratch)
      assert names(root, tree) == ["a.txt"]
    end

    test "a scratch path in a directory that does not exist is a spawn error" do
      root = TestRepo.new()
      scratch = Path.join([TestRepo.tmp_path("vf_git_no_dir"), "index"])

      assert {:error, {:spawn, "cannot copy the index: enoent"}} =
               Wrapper.worktree_tree(TestRepo.handle(root), scratch)
    end
  end
end
