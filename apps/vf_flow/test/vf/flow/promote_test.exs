defmodule Vf.Flow.PromoteTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Promote, TestRepo}
  alias Vf.Git.Wrapper

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "promote" do
    test "fast-forwards master to dev, and records the move", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "ff"))
      dev = TestRepo.tip(dir, "dev")
      master = TestRepo.tip(dir, "master")

      assert %{code: 0} = TestRepo.run(Promote, ["promote"], dir)

      assert TestRepo.tip(dir, "master") == dev
      flow = Enum.find(TestRepo.last_batch(), &(&1.kind == :flow))

      assert {:flow,
              %{op: :other, refs_changed: [%{name: "refs/heads/master", old: ^master, new: ^dev}]}} =
               flow.data
    end

    test "a promote when master already has dev's commit moves nothing and records no flow event",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "same"))
      assert %{code: 0} = TestRepo.run(Promote, ["promote"], dir)
      dev = TestRepo.tip(dir, "dev")

      assert %{code: 0} = TestRepo.run(Promote, ["promote"], dir)

      assert TestRepo.tip(dir, "master") == dev
      refute Enum.any?(TestRepo.last_batch(), &(&1.kind == :flow))
    end

    test "a master that is not behind dev is refused, since only a fast-forward moves it", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "notff"))

      :ok =
        TestRepo.update_ref(
          dir,
          "master",
          TestRepo.commit_on(dir, "master", "master only"),
          TestRepo.tip(dir, "master")
        )

      master = TestRepo.tip(dir, "master")

      assert %{code: 2, err: err} = TestRepo.run(Promote, ["promote"], dir)
      assert err =~ "master cannot fast-forward to dev"
      assert TestRepo.tip(dir, "master") == master
    end

    test "a master that is checked out is refused, because its worktree would be left behind", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "checked"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/master"])

      master = TestRepo.tip(dir, "master")

      assert %{code: 2, err: err} = TestRepo.run(Promote, ["promote"], dir)
      assert err =~ "master is checked out at #{dir}"
      assert TestRepo.tip(dir, "master") == master
    end

    test "a parent branch that does not exist is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "noparentbranch"))
      {:ok, tx} = Wrapper.ref_tx(TestRepo.handle(dir))
      {:ok, tx} = Wrapper.ref_delete(tx, "refs/heads/master", TestRepo.tip(dir, "master"))
      :ok = Wrapper.ref_commit(tx, "test: remove master")

      assert %{code: 2, err: err} = TestRepo.run(Promote, ["promote"], dir)
      assert err =~ "there is no branch master"
    end

    test "a base with no parent recorded is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "noparent"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), [
          "config",
          "--local",
          "--unset-all",
          "gitflow.branch.dev.parent"
        ])

      assert %{code: 2, err: err} = TestRepo.run(Promote, ["promote"], dir)
      assert err =~ "dev has no parent to promote to"
    end

    test "promote takes no arguments, and a repository that vf init has not set up is refused", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))
      assert {:error, {:usage, _}} = TestRepo.act(Promote, TestRepo.cx(dir, ["promote", "now"]))

      plain = TestRepo.plain(TestRepo.fresh(scratch, "plain"))
      assert %{code: 2, err: err} = TestRepo.run(Promote, ["promote"], plain)
      assert err =~ "not initialized"
    end
  end

  describe "git failures stop promote (inject)" do
    test "a failed fast-forward check", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "anc"))

      cx =
        TestRepo.cx(dir, ["promote"],
          fail: FaultRules.callback(:is_ancestor),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Promote, cx)
    end

    test "a failed worktree listing", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "wts"))

      cx =
        TestRepo.cx(dir, ["promote"],
          fail: FaultRules.callback(:worktrees),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Promote, cx)
    end

    test "a failed ref transaction", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "tx"))
      master = TestRepo.tip(dir, "master")

      cx =
        TestRepo.cx(dir, ["promote"],
          fail: FaultRules.callback(:ref_commit),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Promote, cx)
      assert TestRepo.tip(dir, "master") == master
    end

    test "a failed parent read", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cfg"))

      cx =
        TestRepo.cx(dir, ["promote"],
          fail: FaultRules.callback(:config_list),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Promote, cx)
    end
  end
end
