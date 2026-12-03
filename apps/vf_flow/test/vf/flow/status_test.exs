defmodule Vf.Flow.StatusTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Start, Status, TestRepo}
  alias Vf.Git.Wrapper

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "FB-13" do
    test "status prints the golden table of the branch model", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "golden"))

      assert %{code: 0, out: out, err: ""} = TestRepo.run(Status, ["status"], dir)

      assert out == """
             BRANCH       TYPE     PARENT  BASE  WORKTREE
             master       base     -       -     -
             dev          base     master  -     .
             feature/x-y  feature  dev     dev   -
             """
    end

    test "status is read-only: it records its trace and no change", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "readonly"))
      before = {TestRepo.tip(dir, "dev"), TestRepo.config(dir, "^gitflow\\.")}

      assert %{code: 0} = TestRepo.run(Status, ["status"], dir)

      assert {TestRepo.tip(dir, "dev"), TestRepo.config(dir, "^gitflow\\.")} == before
      assert Enum.map(TestRepo.last_batch(), & &1.kind) == [:trace]
    end

    test "a detached worktree has no branch, so it is not listed against a topic", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "detached"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), [
          "worktree",
          "add",
          "--detach",
          Path.join(dir, ".wt/detached")
        ])

      assert %{code: 0, out: out} = TestRepo.run(Status, ["status"], dir)
      assert out =~ ~r{feature/x-y\s+feature\s+dev\s+dev\s+-\n}
    end

    test "a topic with a worktree shows the worktree's path", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "worktree"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/w-z"], dir)

      assert %{code: 0, out: out} = TestRepo.run(Status, ["status"], dir)

      assert out =~ ~r{feature/w-z\s+feature\s+dev\s+dev\s+\.wt/feature/w-z\n}
    end
  end

  describe "refusals and failures" do
    test "status refuses a repository that vf init has not set up", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "uninit"))

      assert %{code: 2, err: err, out: ""} = TestRepo.run(Status, ["status"], dir)
      assert err =~ "not initialized"
    end

    test "status takes no arguments", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))

      assert {:error, {:usage, _}} = TestRepo.act(Status, TestRepo.cx(dir, ["status", "x"]))
    end

    test "a failed branch listing is returned", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "refs"))
      cx = TestRepo.cx(dir, ["status"], fail: FaultRules.callback(:refs), backend: FaultyBackend)

      assert {:error, {:failed, _message}} = TestRepo.act(Status, cx)
    end

    test "a failed worktree listing is returned", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "wts"))

      cx =
        TestRepo.cx(dir, ["status"],
          fail: FaultRules.callback(:worktrees),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Status, cx)
    end

    test "a failed read of a worktree's HEAD is returned", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "heads"))
      cx = TestRepo.cx(dir, ["status"], fail: FaultRules.callback(:head), backend: FaultyBackend)

      assert {:error, {:failed, _message}} = TestRepo.act(Status, cx)
    end
  end
end
