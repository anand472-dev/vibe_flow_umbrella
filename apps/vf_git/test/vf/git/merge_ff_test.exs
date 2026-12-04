defmodule Vf.Git.MergeFfTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{Backend, TestRepo, Wrapper}

  describe "merge_ff" do
    test "moves the checked-out branch to the commits of its upstream, and its files with it" do
      root = ahead()
      topic = TestRepo.oid!(root, "topic")

      assert :ok = Wrapper.merge_ff(h(root), "topic")
      assert TestRepo.oid!(root, "master") == topic
      assert File.exists?(Path.join(root, "other.txt"))
    end

    test "an upstream the branch does not extend is git's error, and the branch does not move" do
      root = diverged()
      before = TestRepo.oid!(root, "master")

      assert {:error, {:failed, code, _output}} = Wrapper.merge_ff(h(root), "topic")
      assert code != 0
      assert TestRepo.oid!(root, "master") == before
    end
  end

  # master is behind topic by one commit that adds a file. HEAD is left on master.
  defp ahead do
    root = TestRepo.new()
    TestRepo.git!(root, ["branch", "topic"])
    TestRepo.git!(root, ["checkout", "-q", "topic"])
    TestRepo.write!(root, "other.txt", "other\n")
    TestRepo.git!(root, ["add", "-A"])
    TestRepo.git!(root, ["commit", "-q", "-m", "other"])
    TestRepo.git!(root, ["checkout", "-q", "master"])
    root
  end

  # master and topic each have a commit the other does not. HEAD is left on master.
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

  defp h(path), do: Backend.handle(path)
end
