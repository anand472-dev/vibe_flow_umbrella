defmodule Vf.Flow.DeleteTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{Delete, FaultRules, FaultyBackend, Start, TestRepo}
  alias Vf.Git.Wrapper

  setup do
    %{scratch: TestRepo.scratch()}
  end

  # A topic with a worktree and one commit that its parent does not have: an unmerged topic.
  defp unmerged_topic(scratch, name) do
    dir = TestRepo.rich(TestRepo.fresh(scratch, name))
    assert %{code: 0} = TestRepo.run(Start, ["start", "feature/gone"], dir)
    TestRepo.commit_on(dir, "feature/gone", "abandoned work")
    dir
  end

  describe "FB-9" do
    test "delete -f on an abandoned topic removes its branch, its worktree and its keys", %{
      scratch: scratch
    } do
      dir = unmerged_topic(scratch, "abandon")

      assert %{code: 0} = TestRepo.run(Delete, ["delete", "feature/gone", "-f"], dir)

      assert TestRepo.tip(dir, "feature/gone") == nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/gone\\.") == []
      refute File.dir?(Path.join(dir, ".wt/feature/gone"))

      batch = TestRepo.last_batch()

      assert {:flow, %{op: :delete, refs_changed: [%{name: "refs/heads/feature/gone", new: nil}]}} =
               Enum.find(batch, &(&1.kind == :flow)).data
    end
  end

  describe "FB-10" do
    test "delete of an unmerged topic without -f is refused, with its rule and its limit", %{
      scratch: scratch
    } do
      dir = unmerged_topic(scratch, "refused")
      tip = TestRepo.tip(dir, "feature/gone")

      assert %{code: 2, err: err} = TestRepo.run(Delete, ["delete", "feature/gone"], dir)

      assert err =~ "feature branch has 1 commit that dev does not have"
      assert err =~ "rule: a topic is deleted once it is merged into its parent; -f abandons it"
      assert TestRepo.tip(dir, "feature/gone") == tip
      assert File.dir?(Path.join(dir, ".wt/feature/gone"))
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/gone\\.base$") != []
    end

    test "a merged topic is deleted without -f", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "merged"))

      assert %{code: 0} = TestRepo.run(Delete, ["delete", "feature/x-y"], dir)
      assert TestRepo.tip(dir, "feature/x-y") == nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/x-y\\.") == []
    end

    test "the count of commits the parent does not have is plural past one", %{scratch: scratch} do
      dir = unmerged_topic(scratch, "plural")
      TestRepo.commit_on(dir, "feature/gone", "more abandoned work")

      assert %{code: 2, err: err} = TestRepo.run(Delete, ["delete", "feature/gone"], dir)
      assert err =~ "has 2 commits that dev does not have"
    end
  end

  describe "refusals" do
    test "the branch that HEAD names is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "head"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/feature/x-y"])

      assert %{code: 2, err: err} = TestRepo.run(Delete, ["delete", "feature/x-y", "-f"], dir)
      assert err =~ "feature/x-y is checked out here"
    end

    test "a branch that is not a topic is a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "notopic"))

      assert %{code: 2, err: err} = TestRepo.run(Delete, ["delete", "dev", "-f"], dir)
      assert err =~ "dev is not a topic branch"
    end

    test "a topic branch that does not exist is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "missing"))

      assert %{code: 2, err: err} = TestRepo.run(Delete, ["delete", "feature/none", "-f"], dir)
      assert err =~ "there is no branch feature/none"
    end

    test "arguments other than a reference and -f are a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))

      assert {:error, {:usage, _}} = TestRepo.act(Delete, TestRepo.cx(dir, ["delete"]))

      assert {:error, {:usage, _}} =
               TestRepo.act(Delete, TestRepo.cx(dir, ["delete", "feature/x-y", "--yes"]))
    end
  end

  describe "git failures stop the delete (inject)" do
    test "a failed worktree removal leaves the branch", %{scratch: scratch} do
      dir = unmerged_topic(scratch, "rmfail")

      cx =
        TestRepo.cx(dir, ["delete", "feature/gone", "-f"],
          fail: FaultRules.run_status(["worktree", "remove"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Delete, cx)
      assert message =~ "worktree remove failed"
      assert TestRepo.tip(dir, "feature/gone") != nil
    end

    test "a failed key removal is returned after the branch is gone", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "keyfail"))

      cx =
        TestRepo.cx(dir, ["delete", "feature/x-y"],
          fail: FaultRules.run_status(["config", "--local", "--unset-all"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Delete, cx)
      assert message =~ "config --local failed"
    end

    test "a failed merge check is returned", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "ancfail"))

      cx =
        TestRepo.cx(dir, ["delete", "feature/x-y"],
          fail: FaultRules.callback(:is_ancestor),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Delete, cx)
      assert TestRepo.tip(dir, "feature/x-y") != nil
    end

    test "a failed commit count for an unmerged topic is returned", %{scratch: scratch} do
      dir = unmerged_topic(scratch, "logfail")

      cx =
        TestRepo.cx(dir, ["delete", "feature/gone"],
          fail: FaultRules.callback(:log_range),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Delete, cx)
    end

    test "a failed ref transaction keeps the branch", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "txfail"))

      cx =
        TestRepo.cx(dir, ["delete", "feature/x-y"],
          fail: FaultRules.callback(:ref_commit),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Delete, cx)
      assert TestRepo.tip(dir, "feature/x-y") != nil
    end
  end
end
