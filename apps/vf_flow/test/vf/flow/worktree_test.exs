defmodule Vf.Flow.WorktreeTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.{TestRepo, TopicType, Worktree}

  setup do
    %{scratch: TestRepo.scratch()}
  end

  test "exclude adds .wt/ once to the exclude file of the repository", %{scratch: scratch} do
    dir = TestRepo.plain(TestRepo.fresh(scratch, "exclude"))
    repo = TestRepo.repo(dir)

    assert :ok = Worktree.exclude(repo)
    assert :ok = Worktree.exclude(repo)

    assert dir
           |> Path.join(".git/info/exclude")
           |> File.read!()
           |> String.split("\n")
           |> Enum.count(&(&1 == ".wt/")) == 1
  end

  test "exclude is an error when the exclude file cannot be written", %{scratch: scratch} do
    dir = TestRepo.plain(TestRepo.fresh(scratch, "blocked"))
    File.rm!(Path.join(dir, ".git/info/exclude"))
    File.mkdir_p!(Path.join(dir, ".git/info/exclude"))

    assert {:error, {:failed, message}} = Worktree.exclude(TestRepo.repo(dir))
    assert message =~ "could not write"
  end

  test "path/3 puts the branch under .wt in the root", %{scratch: scratch} do
    dir = TestRepo.plain(TestRepo.fresh(scratch, "path"))
    type = Enum.find(TopicType.topic_types(), &(&1.name == "feature"))

    assert Worktree.path(TestRepo.repo(dir), type, "feature/x-y") ==
             Path.join(dir, ".wt/feature/x-y")
  end
end
