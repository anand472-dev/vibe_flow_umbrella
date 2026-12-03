defmodule Vf.Git.Conformance.HistoryTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{CommitInfo, NumstatRow, TestRepo, Wrapper}

  describe "GT-5 log_range/3" do
    test "lists the commits reachable from include and not from exclude, on every include" do
      root = TestRepo.new()
      base = TestRepo.oid!(root, "HEAD")
      one = TestRepo.commit!(root, "one")
      two = TestRepo.commit!(root, "two")
      TestRepo.git!(root, ["checkout", "-q", "-b", "side", base])
      side = TestRepo.commit!(root, "side")
      handle = TestRepo.handle(root)

      assert {:ok, commits} = Wrapper.log_range(handle, [two], [base])
      assert Enum.sort(Enum.map(commits, & &1.oid)) == Enum.sort([one, two])
      assert %CommitInfo{oid: ^two, subject: "two"} = Enum.find(commits, &(&1.oid == two))

      assert {:ok, both} = Wrapper.log_range(handle, [two, side], [base])
      assert Enum.sort(Enum.map(both, & &1.oid)) == Enum.sort([one, two, side])
    end

    test "an empty include lists nothing, though HEAD has commits" do
      root = TestRepo.new()

      assert {:ok, []} = Wrapper.log_range(TestRepo.handle(root), [], [])
    end

    test "a commit that does not exist is a failed call" do
      root = TestRepo.new()
      missing = "0123456789abcdef0123456789abcdef01234567"

      assert {:error, {:failed, 128, _output}} = Wrapper.log_range(TestRepo.handle(root), [missing], [])
    end

    test "a directory that does not exist is a spawn error" do
      handle = TestRepo.handle(TestRepo.tmp_path("vf_git_no_dir"))

      assert {:error, {:spawn, _message}} = Wrapper.log_range(handle, ["HEAD"], [])
    end
  end

  describe "GT-6 numstat/2" do
    test "counts the lines added and deleted in each changed path, with paths kept as written" do
      root = TestRepo.new()
      base = TestRepo.oid!(root, "HEAD")
      TestRepo.write!(root, "README.md", "hello\nworld\nagain\n")
      TestRepo.write!(root, "sp ace.txt", "a\nb\n")
      TestRepo.git!(root, ["add", "-A"])
      TestRepo.git!(root, ["commit", "-q", "-m", "change"])

      assert {:ok, rows} = Wrapper.numstat(TestRepo.handle(root), "#{base}..HEAD")

      assert Enum.sort_by(rows, & &1.path) == [
               %NumstatRow{path: "README.md", added: 2, deleted: 0},
               %NumstatRow{path: "sp ace.txt", added: 2, deleted: 0}
             ]
    end

    test "a binary file has no counts" do
      root = TestRepo.new()
      base = TestRepo.oid!(root, "HEAD")
      File.write!(Path.join(root, "data.bin"), <<0, 1, 2, 3>>)
      TestRepo.git!(root, ["add", "-A"])
      TestRepo.git!(root, ["commit", "-q", "-m", "binary"])

      assert {:ok, [%NumstatRow{path: "data.bin", added: nil, deleted: nil}]} =
               Wrapper.numstat(TestRepo.handle(root), "#{base}..HEAD")
    end

    test "a rename is listed as a delete and an add" do
      root = TestRepo.new()
      base = TestRepo.oid!(root, "HEAD")
      TestRepo.git!(root, ["mv", "README.md", "docs.md"])
      TestRepo.git!(root, ["commit", "-q", "-m", "rename"])

      assert {:ok, rows} = Wrapper.numstat(TestRepo.handle(root), "#{base}..HEAD")

      assert Enum.sort_by(rows, & &1.path) == [
               %NumstatRow{path: "README.md", added: 0, deleted: 1},
               %NumstatRow{path: "docs.md", added: 1, deleted: 0}
             ]
    end

    test "a range that does not exist is a failed call" do
      root = TestRepo.new()

      assert {:error, {:failed, 128, _output}} = Wrapper.numstat(TestRepo.handle(root), "no-such..HEAD")
    end
  end

  describe "GT-7 is_ancestor/3" do
    test "an ancestor is true, a commit on another branch is false, and a descendant is false" do
      root = TestRepo.new()
      base = TestRepo.oid!(root, "HEAD")
      main = TestRepo.commit!(root, "main")
      TestRepo.git!(root, ["checkout", "-q", "-b", "side", base])
      side = TestRepo.commit!(root, "side")
      handle = TestRepo.handle(root)

      assert {:ok, true} = Wrapper.is_ancestor(handle, base, main)
      assert {:ok, false} = Wrapper.is_ancestor(handle, side, main)
      assert {:ok, false} = Wrapper.is_ancestor(handle, main, base)
    end

    test "an unknown commit is a failed call" do
      root = TestRepo.new()
      missing = "0123456789abcdef0123456789abcdef01234567"

      assert {:error, {:failed, 128, _output}} = Wrapper.is_ancestor(TestRepo.handle(root), missing, "HEAD")
    end
  end

  describe "GT-8 worktrees/1" do
    test "lists the main checkout and each linked worktree" do
      root = TestRepo.new()
      TestRepo.git!(root, ["branch", "feature/y"])
      linked = TestRepo.worktree!(root, "feature/y")

      assert {:ok, paths} = Wrapper.worktrees(TestRepo.handle(root))

      assert Enum.sort(Enum.map(paths, &TestRepo.canonical/1)) ==
               Enum.sort([TestRepo.canonical(root), TestRepo.canonical(linked)])
    end

    test "a repository with no linked worktree lists its own checkout only" do
      root = TestRepo.new()

      assert {:ok, [path]} = Wrapper.worktrees(TestRepo.handle(root))
      assert TestRepo.canonical(path) == TestRepo.canonical(root)
    end

    test "outside a repository is a failed call" do
      dir = TestRepo.not_a_repo!()

      assert {:error, {:failed, 128, _output}} = Wrapper.worktrees(TestRepo.handle(dir))
    end
  end
end
