defmodule Vf.Flow.RenameTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Rename, Start, TestRepo}
  alias Vf.Git.Wrapper

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "FB-8" do
    test "rename with the worktree move failing rolls the branch and the keys back (inject)", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "move"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/a-b"], dir)
      tip = TestRepo.tip(dir, "feature/a-b")
      keys = TestRepo.config(dir, "^gitflow\\.branch\\.feature/a-b\\.")

      cx =
        TestRepo.cx(dir, ["rename", "feature/a-b", "feature/c-d"],
          fail: FaultRules.run_status(["worktree", "move"]),
          backend: FaultyBackend
        )

      assert {:error, {:usage, message}} = TestRepo.act(Rename, cx)
      assert message =~ "could not move the worktree"

      assert TestRepo.tip(dir, "feature/a-b") == tip
      assert TestRepo.tip(dir, "feature/c-d") == nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/a-b\\.") == keys
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/c-d\\.") == []
      assert File.dir?(Path.join(dir, ".wt/feature/a-b"))

      assert {:ok, %{branch: "feature/a-b"}} =
               Wrapper.head(TestRepo.handle(Path.join(dir, ".wt/feature/a-b")))
    end
  end

  describe "success" do
    test "rename moves the branch, its worktree, the worktree's HEAD and its keys", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "ok"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/a-b"], dir)
      tip = TestRepo.tip(dir, "feature/a-b")

      assert %{code: 0} = TestRepo.run(Rename, ["rename", "feature/a-b", "feature/c-d"], dir)

      assert TestRepo.tip(dir, "feature/c-d") == tip
      assert TestRepo.tip(dir, "feature/a-b") == nil
      assert File.dir?(Path.join(dir, ".wt/feature/c-d"))
      refute File.dir?(Path.join(dir, ".wt/feature/a-b"))

      assert {:ok, %{branch: "feature/c-d"}} =
               Wrapper.head(TestRepo.handle(Path.join(dir, ".wt/feature/c-d")))

      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/a-b\\.") == []

      keys = dir |> TestRepo.config("^gitflow\\.branch\\.feature/c-d\\.") |> Map.new()
      assert keys["gitflow.branch.feature/c-d.base"] == "dev"
      assert keys["gitflow.branch.feature/c-d.vfinstance"] != nil

      batch = TestRepo.last_batch()

      assert {:flow, %{op: :rename, refs_changed: [_from, _to]}} =
               Enum.find(batch, &(&1.kind == :flow)).data
    end

    test "rename of a topic without a worktree moves its branch and keys", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "nowt"))

      assert %{code: 0} = TestRepo.run(Rename, ["rename", "feature/x-y", "feature/x-z"], dir)

      assert TestRepo.tip(dir, "feature/x-z") != nil
      assert TestRepo.tip(dir, "feature/x-y") == nil

      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/x-z\\.base$") == [
               {"gitflow.branch.feature/x-z.base", "dev"}
             ]
    end
  end

  describe "refusals" do
    test "a rename that keeps no name, or changes the type, is a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "usage"))

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "feature/x-y", "feature"], dir)

      assert err =~ "feature needs a name"

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "feature/x-y", "bugfix/x-y"], dir)

      assert err =~ "rename keeps the type of the topic"

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "feature/x-y", "nothing/x"], dir)

      assert err =~ "does not start with a topic prefix"
    end

    test "a rename from a branch that is not a topic, or that does not exist, is refused", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "from"))

      assert %{code: 2, err: err} = TestRepo.run(Rename, ["rename", "dev", "feature/q-r"], dir)
      assert err =~ "dev is not a topic branch"

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "feature/none", "feature/q-r"], dir)

      assert err =~ "there is no branch feature/none"
    end

    test "a rename onto a branch that exists is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "exists"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/taken"], dir)

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "feature/x-y", "feature/taken"], dir)

      assert err =~ "branch feature/taken already exists"
    end

    test "a release named alone cannot be the new name of a topic", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "bare"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "release/v2.0.0"], dir)

      assert %{code: 2, err: err} =
               TestRepo.run(Rename, ["rename", "release/v2.0.0", "release"], dir)

      assert err =~ "release needs a name after release/"
    end

    test "arguments other than two references are a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))

      assert {:error, {:usage, _}} =
               TestRepo.act(Rename, TestRepo.cx(dir, ["rename", "feature/x-y"]))
    end
  end

  describe "git failures stop the rename (inject)" do
    test "a failed ref transaction changes nothing", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "tx"))

      cx =
        TestRepo.cx(dir, ["rename", "feature/x-y", "feature/x-z"],
          fail: FaultRules.callback(:ref_commit),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Rename, cx)
      assert TestRepo.tip(dir, "feature/x-y") != nil
      assert TestRepo.tip(dir, "feature/x-z") == nil
    end

    test "a failed HEAD update of the moved worktree undoes the move (inject)", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "head"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/a-b"], dir)
      tip = TestRepo.tip(dir, "feature/a-b")

      cx =
        TestRepo.cx(dir, ["rename", "feature/a-b", "feature/c-d"],
          fail: FaultRules.run_status(["symbolic-ref"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Rename, cx)
      assert TestRepo.tip(dir, "feature/a-b") == tip
      assert File.dir?(Path.join(dir, ".wt/feature/a-b"))

      assert {:ok, %{branch: "feature/a-b"}} =
               Wrapper.head(TestRepo.handle(Path.join(dir, ".wt/feature/a-b")))
    end

    test "a failed key write after a worktree move puts the worktree back on its old branch (inject)",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "undomove"))
      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/a-b"], dir)
      tip = TestRepo.tip(dir, "feature/a-b")

      cx =
        TestRepo.cx(dir, ["rename", "feature/a-b", "feature/c-d"],
          fail: FaultRules.config_set(".base"),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Rename, cx)
      assert TestRepo.tip(dir, "feature/a-b") == tip
      assert File.dir?(Path.join(dir, ".wt/feature/a-b"))

      assert {:ok, %{branch: "feature/a-b"}} =
               Wrapper.head(TestRepo.handle(Path.join(dir, ".wt/feature/a-b")))
    end

    test "a failed key write undoes the rename of the branch (inject)", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "keyset"))

      cx =
        TestRepo.cx(dir, ["rename", "feature/x-y", "feature/x-z"],
          fail: FaultRules.config_set(".base"),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Rename, cx)
      assert TestRepo.tip(dir, "feature/x-y") != nil
      assert TestRepo.tip(dir, "feature/x-z") == nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/x-y\\.base$") != []
    end

    test "a failed key removal undoes the keys that were moved (inject)", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "keyunset"))

      cx =
        TestRepo.cx(dir, ["rename", "feature/x-y", "feature/x-z"],
          fail:
            FaultRules.run_status([
              "config",
              "--local",
              "--unset-all",
              "gitflow.branch.feature/x-y.base"
            ]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Rename, cx)
      assert TestRepo.tip(dir, "feature/x-y") != nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/x-z\\.") == []
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/x-y\\.base$") != []
    end
  end
end
