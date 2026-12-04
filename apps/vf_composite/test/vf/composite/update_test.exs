defmodule Vf.Composite.UpdateTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  alias Vf.Composite.{TestRepo, Update}
  alias Vf.Git.Wrapper

  setup do
    scratch = TestRepo.scratch()
    dir = TestRepo.init(Path.join(scratch, "repo"))
    wt = TestRepo.start(dir, "feature/x")
    _setup_batches = TestRepo.last_batch()
    %{dir: dir, wt: wt}
  end

  describe "update" do
    test "a topic with no commits of its own moves forward to its base, by fast-forward", ctx do
      dev = TestRepo.commit_file(ctx.dir, "dev.txt", "dev\n", "dev work")
      topic = TestRepo.tip(ctx.dir, "feature/x")

      assert %{code: 0, out: "update: done\n"} = TestRepo.run(Update, ["update"], ctx.wt)

      assert TestRepo.tip(ctx.dir, "feature/x") == dev
      assert TestRepo.tip(ctx.dir, "feature/x") != topic

      flow = Enum.find(TestRepo.last_batch(), &(&1.kind == :flow))

      assert {:flow,
              %{
                op: :update,
                refs_changed: [%{name: "refs/heads/feature/x", old: ^topic, new: ^dev}]
              }} =
               flow.data
    end

    test "a topic with commits of its own is rebased onto the moved base", ctx do
      topic_commit = TestRepo.commit_file(ctx.wt, "topic.txt", "topic\n", "topic work")
      dev = TestRepo.commit_file(ctx.dir, "dev.txt", "dev\n", "dev work")

      assert %{code: 0} = TestRepo.run(Update, ["update"], ctx.wt)

      moved = TestRepo.tip(ctx.dir, "feature/x")
      assert moved != topic_commit
      assert {:ok, true} = Wrapper.is_ancestor(TestRepo.handle(ctx.dir), dev, moved)
      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "dev is rebased onto master when master has a commit that dev does not", ctx do
      %{dir: dir} = ctx
      TestRepo.commit_file(dir, "dev.txt", "dev\n", "dev work")
      dev_own = TestRepo.tip(dir, "dev")
      :ok = Wrapper.switch(TestRepo.handle(dir), "master")
      master = TestRepo.commit_file(dir, "hotfix.txt", "hotfix\n", "hotfix on master")
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")

      assert %{code: 0} = TestRepo.run(Update, ["update"], dir)

      dev = TestRepo.tip(dir, "dev")
      assert dev != dev_own
      assert {:ok, true} = Wrapper.is_ancestor(TestRepo.handle(dir), master, dev)
      assert File.exists?(Path.join(dir, "hotfix.txt"))
      assert File.exists?(Path.join(dir, "dev.txt"))
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a topic whose base already holds nothing new is up to date, and nothing moves", ctx do
      topic = TestRepo.tip(ctx.dir, "feature/x")

      assert %{code: 0} = TestRepo.run(Update, ["update"], ctx.wt)

      assert TestRepo.tip(ctx.dir, "feature/x") == topic
      refute Enum.any?(TestRepo.last_batch() || [], &(&1.kind == :flow))
    end

    test "master has no base to update from, so it is refused", ctx do
      :ok = Wrapper.switch(TestRepo.handle(ctx.dir), "master")

      assert %{code: 2, err: err} = TestRepo.run(Update, ["update"], ctx.dir)
      assert err == "vf update: master has no base to update from\n"
    end

    test "a conflict exits 3, and --abort puts the topic back", ctx do
      topic = TestRepo.commit_file(ctx.wt, "README.md", "topic\n", "topic readme")
      TestRepo.commit_file(ctx.dir, "README.md", "dev\n", "dev readme")

      assert %{code: 3, out: out} = TestRepo.run(Update, ["update"], ctx.wt)
      assert out =~ "vf update --continue"

      assert %{code: 0, out: "update: aborted\n"} =
               TestRepo.run(Update, ["update", "--abort"], ctx.wt)

      assert TestRepo.tip(ctx.dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "a conflict exits 3, and --continue finishes once it is resolved", ctx do
      TestRepo.commit_file(ctx.wt, "README.md", "topic\n", "topic readme")
      dev = TestRepo.commit_file(ctx.dir, "README.md", "dev\n", "dev readme")
      assert %{code: 3} = TestRepo.run(Update, ["update"], ctx.wt)

      File.write!(Path.join(ctx.wt, "README.md"), "resolved\n")
      :ok = Wrapper.add(TestRepo.handle(ctx.wt), ["README.md"])

      assert %{code: 0} = TestRepo.run(Update, ["update", "--continue"], ctx.wt)

      assert {:ok, true} =
               Wrapper.is_ancestor(
                 TestRepo.handle(ctx.dir),
                 dev,
                 TestRepo.tip(ctx.dir, "feature/x")
               )

      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "an update is refused while a rebase run is in progress, and nothing moves", ctx do
      TestRepo.commit_file(ctx.wt, "README.md", "topic\n", "topic readme")
      TestRepo.commit_file(ctx.dir, "README.md", "dev\n", "dev readme")
      assert %{code: 3} = TestRepo.run(Update, ["update"], ctx.wt)
      topic = TestRepo.tip(ctx.dir, "feature/x")

      assert %{code: 2, err: err} = TestRepo.run(Update, ["update"], ctx.wt)
      assert err =~ "a run of update is in progress: continue it with vf update --continue"
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
    end

    test "--continue with no run in progress is refused, with exit 2", ctx do
      assert %{code: 2, err: err} = TestRepo.run(Update, ["update", "--continue"], ctx.wt)
      assert err =~ "vf update: no update run is in progress"
    end

    test "a detached HEAD is refused", ctx do
      :ok = Wrapper.detach(TestRepo.handle(ctx.wt), TestRepo.head(ctx.wt))

      assert %{code: 2, err: err} = TestRepo.run(Update, ["update"], ctx.wt)
      assert err == "vf update: HEAD is detached: check out a branch first\n"
    end

    test "an argument other than --continue or --abort is a usage error", ctx do
      assert %{code: 2, err: err} = TestRepo.run(Update, ["update", "--all"], ctx.wt)
      assert err == "vf update: update takes no argument, or --continue or --abort\n"
    end
  end
end
