defmodule Vf.Composite.SyncTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  alias Vf.Composite.{Sync, TestRepo}
  alias Vf.Flow.Init
  alias Vf.Git.Wrapper

  # An origin with a master and a dev, and a clone of it that has the flow set up. The clone's HEAD is on
  # `main`, so no base is checked out, and a topic `feature/x` is started in its own worktree.
  setup do
    scratch = TestRepo.scratch()
    origin = TestRepo.init(Path.join(scratch, "origin"))
    dir = clone(scratch, origin)
    wt = TestRepo.start(dir, "feature/x")
    _setup_batches = TestRepo.last_batch()
    %{scratch: scratch, origin: origin, dir: dir, wt: wt}
  end

  defp clone(scratch, origin) do
    dest = Path.join(scratch, "clone")
    {:ok, ^dest} = Wrapper.clone(TestRepo.handle(scratch), origin, dest)
    dir = TestRepo.real(dest)
    # A clone takes no identity from the template, and CI has no global one.
    TestRepo.set_config(dir, "user.name", "vf test")
    TestRepo.set_config(dir, "user.email", "vf@example.invalid")
    assert %{code: 0} = TestRepo.run(Init, ["init"], dir)
    :ok = Wrapper.switch(TestRepo.handle(dir), "main")
    dir
  end

  describe "sync" do
    test "fetches, fast-forwards the base, and rebases the topic onto it, in that order", ctx do
      %{dir: dir, wt: wt} = ctx
      dev_before = TestRepo.tip(dir, "dev")
      topic_own = TestRepo.commit_file(wt, "topic.txt", "topic\n", "topic work")
      remote = TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{code: 0, out: "sync: done\n", err: ""} = TestRepo.run(Sync, ["sync"], wt)

      assert TestRepo.tip(dir, "dev") == remote
      topic = TestRepo.tip(dir, "feature/x")
      assert {:ok, true} = Wrapper.is_ancestor(TestRepo.handle(dir), remote, topic)
      refute File.exists?(TestRepo.state_file(dir))

      flow = Enum.find(TestRepo.last_batch(), &(&1.kind == :flow))

      assert {:flow,
              %{
                op: :other,
                refs_changed: [
                  %{name: "refs/heads/dev", old: ^dev_before, new: ^remote},
                  %{name: "refs/heads/feature/x", old: ^topic_own, new: ^topic}
                ]
              }} = flow.data
    end

    test "a conflict exits 3, --abort puts the topic and the base back, and --continue finishes",
         ctx do
      %{dir: dir, wt: wt} = ctx
      dev_before = TestRepo.tip(dir, "dev")
      topic_before = TestRepo.commit_file(wt, "README.md", "topic\n", "topic readme")
      TestRepo.commit_file(ctx.origin, "README.md", "remote\n", "remote readme")

      assert %{code: 3, out: out} = TestRepo.run(Sync, ["sync"], wt)
      assert out =~ "sync: stopped at rebase: a conflict"
      assert out =~ "vf sync --continue"

      assert %{code: 0, out: "sync: aborted\n"} = TestRepo.run(Sync, ["sync", "--abort"], wt)
      assert TestRepo.tip(dir, "feature/x") == topic_before
      assert TestRepo.tip(dir, "dev") == dev_before
      assert {:ok, %{rebasing?: false}} = Wrapper.head(TestRepo.handle(wt))
      refute File.exists?(TestRepo.state_file(dir))

      assert %{code: 3} = TestRepo.run(Sync, ["sync"], wt)
      File.write!(Path.join(wt, "README.md"), "resolved\n")
      :ok = Wrapper.add(TestRepo.handle(wt), ["README.md"])

      assert %{code: 0, out: "sync: done\n"} = TestRepo.run(Sync, ["sync", "--continue"], wt)
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a base that has diverged from its remote is refused before any branch moves", ctx do
      %{dir: dir, wt: wt} = ctx
      local = TestRepo.commit_on(dir, "dev", "local only on dev")
      topic = TestRepo.tip(dir, "feature/x")
      TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], wt)
      assert err =~ "vf sync: dev cannot fast-forward to refs/remotes/origin/dev"
      assert TestRepo.tip(dir, "dev") == local
      assert TestRepo.tip(dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a base that a worktree has checked out is refused, because it would be left behind",
         ctx do
      %{dir: dir, wt: wt} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      dev = TestRepo.tip(dir, "dev")
      TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], wt)
      assert err =~ "vf sync: dev is checked out at"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a local base that is ahead of its remote is left as it is", ctx do
      %{dir: dir, wt: wt} = ctx
      local = TestRepo.commit_on(dir, "dev", "local only on dev")

      assert %{code: 0} = TestRepo.run(Sync, ["sync"], wt)
      assert TestRepo.tip(dir, "dev") == local
    end

    test "dev is fast-forwarded to master when branches.linear is set, and not when it is not",
         ctx do
      %{dir: dir, wt: wt} = ctx
      master = TestRepo.commit_on(dir, "master", "master ahead of dev")

      assert %{code: 0} = TestRepo.run(Sync, ["sync"], wt)
      assert TestRepo.tip(dir, "dev") == master

      other = TestRepo.commit_on(dir, "master", "master ahead again")

      assert %{code: 0} =
               TestRepo.run(Sync, ["sync"], wt,
                 policy: TestRepo.policy(%{"branches.linear" => {:bool, false}})
               )

      assert TestRepo.tip(dir, "dev") == master
      refute TestRepo.tip(dir, "dev") == other
    end

    test "a remote with no master has nothing to fast-forward for it, and the topic is still rebased" do
      scratch = TestRepo.scratch()
      plain = TestRepo.plain(Path.join(scratch, "remote"))
      dir = clone(scratch, plain)
      wt = TestRepo.start(dir, "feature/x")

      assert %{code: 0, out: "sync: done\n"} = TestRepo.run(Sync, ["sync"], wt)
      assert TestRepo.tip(dir, "feature/x") == TestRepo.tip(dir, "dev")
      assert plain != dir
    end

    test "a local base that does not exist is left alone, and nothing is created for it", ctx do
      %{dir: dir, wt: wt} = ctx
      TestRepo.delete_branch(dir, "master")

      assert %{code: 0} = TestRepo.run(Sync, ["sync"], wt)
      assert TestRepo.tip(dir, "master") == nil
    end

    test "a repository with no remote is a failed fetch, and nothing moves" do
      scratch = TestRepo.scratch()
      dir = TestRepo.init(Path.join(scratch, "solo"))
      wt = TestRepo.start(dir, "feature/x")
      topic = TestRepo.tip(dir, "feature/x")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], wt)
      assert err =~ "vf sync: could not fetch origin"
      assert TestRepo.tip(dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "dev is not a topic, so sync is refused from it", ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], dir)
      assert err == "vf sync: dev is not a topic branch\n"
    end

    test "a sync is refused while a run is in progress", ctx do
      %{dir: dir, wt: wt} = ctx
      TestRepo.commit_file(wt, "README.md", "topic\n", "topic readme")
      TestRepo.commit_file(ctx.origin, "README.md", "remote\n", "remote readme")
      assert %{code: 3} = TestRepo.run(Sync, ["sync"], wt)

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], wt)
      assert err =~ "a run of sync is in progress"
      assert File.exists?(TestRepo.state_file(dir))
    end

    test "--continue and --abort with no run in progress are refused", ctx do
      for argument <- ["--continue", "--abort"] do
        assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync", argument], ctx.wt)
        assert err =~ "vf sync: no sync run is in progress"
      end
    end

    test "a bad argument is a usage error, and nothing is recorded", ctx do
      _ = TestRepo.last_batch()
      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync", "--force"], ctx.wt)
      assert err == "vf sync: sync takes no argument, or --continue or --abort\n"
      assert TestRepo.last_batch() == nil
    end
  end
end
