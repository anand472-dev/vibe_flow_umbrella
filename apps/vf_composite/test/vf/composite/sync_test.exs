defmodule Vf.Composite.SyncTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  alias Vf.Composite.{FakeJust, State, Sync, TestRepo}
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

  # The policy that names the recipes of the retest, as the policy of a repository has them.
  defp recipes do
    TestRepo.policy(%{
      "just.check_recipe" => {:str, "vf-check"},
      "just.test_recipe" => {:str, "vf-test"}
    })
  end

  # The base moves on the remote, so the sync fast-forwards dev and rebases the topic, which the retest then
  # tests. Returns the topic as it was before the sync.
  defp moved_base(ctx) do
    topic = TestRepo.commit_file(ctx.wt, "topic.txt", "topic\n", "topic work")
    TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")
    topic
  end

  # A justfile in the topic's worktree, where the retest runs. Its recipes are answered by the fake `just`.
  defp justfile(wt),
    do: File.write!(Path.join(wt, "justfile"), "vf-check:\n    true\n\nvf-test:\n    true\n")

  # Runs the verb with a `just` that answers `codes`, found on the PATH first.
  defp tested(ctx, codes, argv) do
    bin = Path.join(ctx.scratch, "bin")
    FakeJust.write!(bin, codes)
    path = bin <> ":" <> System.get_env("PATH", "")
    TestRepo.run(Sync, argv, ctx.wt, env: %{"PATH" => path}, policy: recipes())
  end

  describe "sync" do
    test "fetches, fast-forwards the base, and rebases the topic onto it, in that order", ctx do
      %{dir: dir, wt: wt} = ctx
      dev_before = TestRepo.tip(dir, "dev")
      topic_own = TestRepo.commit_file(wt, "topic.txt", "topic\n", "topic work")
      remote = TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{
               code: 0,
               out:
                 "feature/x: not pushed, so there is nothing to fast-forward\nSKIP retest: no justfile in the repository\nsync: done\n",
               err: ""
             } = TestRepo.run(Sync, ["sync"], wt)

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

      assert %{code: 0, out: "SKIP retest: no justfile in the repository\nsync: done\n"} =
               TestRepo.run(Sync, ["sync", "--continue"], wt)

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

      assert %{
               code: 0,
               out:
                 "feature/x: not pushed, so there is nothing to fast-forward\nSKIP retest: no justfile in the repository\nsync: done\n"
             } = TestRepo.run(Sync, ["sync"], wt)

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

    test "a sync from a branch that is neither a topic nor a base is refused, and nothing moves",
         ctx do
      # The clone's HEAD is on main from the setup, which is neither a topic nor a base.
      %{dir: dir} = ctx
      main = TestRepo.tip(dir, "main")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], dir)
      assert err == "vf sync: main is not a topic or base branch\n"
      assert TestRepo.tip(dir, "main") == main
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a sync from dev fast-forwards dev to its remote, updates its worktree, and stops there",
         ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      remote = TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{code: 0, out: out, err: ""} = TestRepo.run(Sync, ["sync"], dir)
      assert out =~ "dev: fast-forwarded to origin/dev\n"
      assert String.ends_with?(out, "sync: done\n")
      assert TestRepo.tip(dir, "dev") == remote
      assert File.read!(Path.join(dir, "remote.txt")) == "remote\n"
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a base that has diverged from its remote is refused with exit 2, names vf update, and changes nothing",
         ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      local = TestRepo.commit_file(dir, "local.txt", "local\n", "local dev work")
      TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], dir)
      assert err =~ "vf sync: dev has commits that origin does not have"
      assert err =~ "run vf update on dev first"
      assert TestRepo.tip(dir, "dev") == local
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a base that is up to date with its remote exits 0, and says so", ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      dev = TestRepo.tip(dir, "dev")

      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], dir)
      assert out == "dev: up to date with origin/dev\nsync: done\n"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a base that is ahead of its remote is left as it is, and says so", ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      local = TestRepo.commit_file(dir, "local.txt", "local\n", "local dev work")

      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], dir)
      assert out =~ "dev: ahead of origin/dev, so there is nothing to apply\n"
      assert TestRepo.tip(dir, "dev") == local
    end

    test "a checked-out base that origin does not have continues, and says so", ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      dev = TestRepo.tip(dir, "dev")
      TestRepo.delete_branch(ctx.origin, "dev")

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["update-ref", "-d", "refs/remotes/origin/dev"])

      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], dir)
      assert out =~ "dev: not pushed, so there is nothing to fast-forward\n"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a checked-out base that its fast-forward would overwrite is refused with git's message, and nothing moves",
         ctx do
      %{dir: dir} = ctx
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
      dev = TestRepo.tip(dir, "dev")
      TestRepo.commit_file(ctx.origin, "remote.txt", "remote\n", "remote work")
      File.write!(Path.join(dir, "remote.txt"), "untracked\n")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], dir)
      assert err =~ "vf sync: could not fast-forward to refs/remotes/origin/dev"
      assert TestRepo.tip(dir, "dev") == dev
      assert File.read!(Path.join(dir, "remote.txt")) == "untracked\n"
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a topic that is behind its remote is fast-forwarded before it is rebased", ctx do
      %{dir: dir, wt: wt} = ctx
      TestRepo.move_branch(ctx.origin, "feature/x", TestRepo.tip(ctx.origin, "dev"), :absent)
      remote = TestRepo.commit_on(ctx.origin, "feature/x", "remote topic work")

      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], wt)
      assert out =~ "feature/x: fast-forwarded to origin/feature/x\n"
      assert TestRepo.tip(dir, "feature/x") == remote
    end

    test "a topic that has diverged from its remote is refused with exit 2, and nothing moves",
         ctx do
      %{dir: dir, wt: wt} = ctx
      topic = TestRepo.commit_file(wt, "topic.txt", "topic\n", "topic work")
      TestRepo.move_branch(ctx.origin, "feature/x", TestRepo.tip(ctx.origin, "dev"), :absent)
      TestRepo.commit_on(ctx.origin, "feature/x", "remote topic work")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync"], wt)
      assert err =~ "vf sync: feature/x has diverged from origin/feature/x"
      assert TestRepo.tip(dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a topic that is not pushed continues, and says so", ctx do
      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], ctx.wt)
      assert out =~ "feature/x: not pushed, so there is nothing to fast-forward\n"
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

  describe "the retest" do
    test "a passing retest finishes the sync, and prints each step", ctx do
      moved_base(ctx)
      justfile(ctx.wt)

      assert %{code: 0, out: out, err: ""} =
               tested(ctx, %{"vf-check" => 0, "vf-test" => 0}, ["sync"])

      assert out =~ "PASS check: vf-check\n"
      assert out =~ "PASS test: vf-test\n"
      assert String.ends_with?(out, "sync: done\n")
      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "a failing test recipe stops the sync with exit 3, and --abort puts the topic and the base back",
         ctx do
      dev = TestRepo.tip(ctx.dir, "dev")
      topic = moved_base(ctx)
      justfile(ctx.wt)

      assert %{code: 3, out: out} = tested(ctx, %{"vf-check" => 0, "vf-test" => 1}, ["sync"])
      assert out =~ "FAIL test: vf-test exited 1\n"
      assert out =~ "sync: stopped at retest: the retest failed: test-failed\n"
      assert out =~ "vf sync --continue"

      assert {:ok, %State{status: {:stopped, :retest, "vf sync --continue"}}} =
               State.read(TestRepo.repo(ctx.dir))

      assert TestRepo.tip(ctx.dir, "feature/x") != topic

      assert %{code: 0, out: "sync: aborted\n"} = TestRepo.run(Sync, ["sync", "--abort"], ctx.wt)
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
      assert TestRepo.tip(ctx.dir, "dev") == dev

      assert {:ok, %{rebasing?: false, branch: "feature/x"}} =
               Wrapper.head(TestRepo.handle(ctx.wt))

      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "--continue after the failing test is fixed runs the retest again, and finishes", ctx do
      moved_base(ctx)
      justfile(ctx.wt)
      assert %{code: 3} = tested(ctx, %{"vf-check" => 0, "vf-test" => 1}, ["sync"])

      assert %{code: 0, out: out} =
               tested(ctx, %{"vf-check" => 0, "vf-test" => 0}, ["sync", "--continue"])

      assert out =~ "PASS test: vf-test\n"
      assert String.ends_with?(out, "sync: done\n")
      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "a failing check stops the sync, and the test recipe does not run", ctx do
      moved_base(ctx)
      justfile(ctx.wt)

      assert %{code: 3, out: out} = tested(ctx, %{"vf-check" => 1, "vf-test" => 0}, ["sync"])
      assert out =~ "SKIP test: the check failed, so the test recipe does not run\n"
      assert out =~ "sync: stopped at retest: the retest failed: check-failed\n"
      refute out =~ "ran vf-test"
    end

    test "a missing justfile skips the retest, and the sync says so", ctx do
      topic = moved_base(ctx)

      assert %{code: 0, out: out} = TestRepo.run(Sync, ["sync"], ctx.wt, policy: recipes())

      assert out ==
               "feature/x: not pushed, so there is nothing to fast-forward\nSKIP retest: no justfile in the repository\nsync: done\n"

      assert TestRepo.tip(ctx.dir, "feature/x") != topic
    end

    test "a justfile with no just on the PATH stops the sync, and --continue after installing it finishes",
         ctx do
      moved_base(ctx)
      justfile(ctx.wt)
      git_only = Path.join(ctx.scratch, "git-only")
      File.mkdir_p!(git_only)
      File.ln_s!(System.find_executable("git"), Path.join(git_only, "git"))

      env = %{"PATH" => git_only}

      assert %{code: 3, out: out} =
               TestRepo.run(Sync, ["sync"], ctx.wt, env: env, policy: recipes())

      assert out =~ "sync: stopped at retest: just is not on PATH: install just, then continue\n"

      assert %{code: 0} = tested(ctx, %{"vf-check" => 0, "vf-test" => 0}, ["sync", "--continue"])
    end

    test "a justfile that cannot be read stops the sync, and says so", ctx do
      moved_base(ctx)
      justfile(ctx.wt)
      bin = Path.join(ctx.scratch, "bin")
      FakeJust.broken!(bin)
      path = bin <> ":" <> System.get_env("PATH", "")

      assert %{code: 3, out: out} =
               TestRepo.run(Sync, ["sync"], ctx.wt, env: %{"PATH" => path}, policy: recipes())

      assert out =~ "sync: stopped at retest: just --dump exited 1"
    end

    test "--abort after a retest stop is refused when a local change would be lost, and the state is kept",
         ctx do
      moved_base(ctx)
      justfile(ctx.wt)
      assert %{code: 3} = tested(ctx, %{"vf-check" => 0, "vf-test" => 1}, ["sync"])
      moved = TestRepo.tip(ctx.dir, "feature/x")

      # remote.txt came with the rebase, so the reset back to the old topic would remove it.
      File.write!(Path.join(ctx.wt, "remote.txt"), "local edit\n")

      assert %{code: 2} = TestRepo.run(Sync, ["sync", "--abort"], ctx.wt)
      assert TestRepo.tip(ctx.dir, "feature/x") == moved
      assert File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "--abort after a retest stop is refused when the branch has moved since, and the state is kept",
         ctx do
      %{dir: dir, wt: wt} = ctx
      moved_base(ctx)
      justfile(wt)
      assert %{code: 3} = tested(ctx, %{"vf-check" => 0, "vf-test" => 1}, ["sync"])
      later = TestRepo.commit_file(wt, "later.txt", "later\n", "work after the stop")

      assert %{code: 2, err: err} = TestRepo.run(Sync, ["sync", "--abort"], wt)
      assert err =~ "feature/x has moved since the retest stopped the run"
      assert TestRepo.tip(dir, "feature/x") == later
      assert File.exists?(TestRepo.state_file(dir))
    end

    test "--abort after a retest stop also puts back a topic that was fast-forwarded before the rebase",
         ctx do
      %{dir: dir, wt: wt} = ctx
      topic = TestRepo.tip(dir, "feature/x")
      TestRepo.move_branch(ctx.origin, "feature/x", TestRepo.tip(ctx.origin, "dev"), :absent)
      TestRepo.commit_on(ctx.origin, "feature/x", "remote topic work")
      justfile(wt)
      assert %{code: 3} = tested(ctx, %{"vf-check" => 0, "vf-test" => 1}, ["sync"])

      assert %{code: 0, out: "sync: aborted\n"} = TestRepo.run(Sync, ["sync", "--abort"], wt)
      assert TestRepo.tip(dir, "feature/x") == topic
      assert {:ok, %{rebasing?: false, branch: "feature/x"}} = Wrapper.head(TestRepo.handle(wt))
      refute File.exists?(TestRepo.state_file(dir))
    end
  end
end
