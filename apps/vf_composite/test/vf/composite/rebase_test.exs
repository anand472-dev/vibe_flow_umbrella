defmodule Vf.Composite.RebaseTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  alias Vf.Composite.{Rebase, State, TestRepo}
  alias Vf.Git.Wrapper

  setup do
    scratch = TestRepo.scratch()
    dir = TestRepo.init(Path.join(scratch, "repo"))
    wt = TestRepo.start(dir, "feature/x")
    %{dir: dir, wt: wt}
  end

  # The topic has one commit of its own, and dev has moved on, in another file.
  defp diverge(%{dir: dir, wt: wt}) do
    topic = TestRepo.commit_file(wt, "topic.txt", "topic\n", "topic work")
    dev = TestRepo.commit_file(dir, "dev.txt", "dev\n", "dev work")
    %{topic: topic, dev: dev}
  end

  # The topic and dev both change README.md, so the rebase conflicts.
  defp conflict(%{dir: dir, wt: wt}) do
    topic = TestRepo.commit_file(wt, "README.md", "topic\n", "topic readme")
    TestRepo.commit_file(dir, "README.md", "dev\n", "dev readme")
    topic
  end

  describe "rebase" do
    test "rebases the topic onto its base, records the move, and removes the state", ctx do
      %{topic: topic, dev: dev} = diverge(ctx)

      assert %{code: 0, out: "rebase: done\n", err: ""} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      moved = TestRepo.tip(ctx.dir, "feature/x")
      assert moved != topic
      assert {:ok, true} = Wrapper.is_ancestor(TestRepo.handle(ctx.dir), dev, moved)
      refute File.exists?(TestRepo.state_file(ctx.dir))

      flow = Enum.find(TestRepo.last_batch(), &(&1.kind == :flow))

      assert {:flow,
              %{
                op: :rebase,
                refs_changed: [%{name: "refs/heads/feature/x", old: ^topic, new: ^moved}]
              }} =
               flow.data
    end

    test "a topic that is up to date is not moved, and records no flow event", ctx do
      assert %{code: 0} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      topic = TestRepo.tip(ctx.dir, "feature/x")

      assert %{code: 0} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      assert TestRepo.tip(ctx.dir, "feature/x") == topic
      refute Enum.any?(TestRepo.last_batch(), &(&1.kind == :flow))
    end

    test "a conflict exits 3, keeps the state, and names the command that continues it", ctx do
      topic = conflict(ctx)

      assert %{code: 3, out: out} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert out =~ "rebase: stopped at rebase: a conflict"
      assert out =~ "vf rebase --continue"

      assert {:ok, %State{status: {:stopped, :rebase, "vf rebase --continue"}}} =
               State.read(TestRepo.repo(ctx.dir))

      assert TestRepo.tip(ctx.dir, "feature/x") == topic
    end

    test "--continue after the conflict is resolved finishes the rebase and removes the state",
         ctx do
      conflict(ctx)
      assert %{code: 3} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      File.write!(Path.join(ctx.wt, "README.md"), "resolved\n")
      :ok = Wrapper.add(TestRepo.handle(ctx.wt), ["README.md"])

      assert %{code: 0, out: "rebase: done\n"} =
               TestRepo.run(Rebase, ["rebase", "--continue"], ctx.wt)

      refute File.exists?(TestRepo.state_file(ctx.dir))
      assert {:ok, %{rebasing?: false}} = Wrapper.head(TestRepo.handle(ctx.wt))
    end

    test "--continue while the conflict is not resolved stops again, with exit 3", ctx do
      conflict(ctx)
      assert %{code: 3} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      assert %{code: 3} = TestRepo.run(Rebase, ["rebase", "--continue"], ctx.wt)
      assert File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "--abort puts the topic back where it was, and removes the state", ctx do
      topic = conflict(ctx)
      assert %{code: 3} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      assert %{code: 0, out: "rebase: aborted\n"} =
               TestRepo.run(Rebase, ["rebase", "--abort"], ctx.wt)

      assert TestRepo.tip(ctx.dir, "feature/x") == topic

      assert {:ok, %{rebasing?: false, branch: "feature/x"}} =
               Wrapper.head(TestRepo.handle(ctx.wt))

      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "--continue and --abort with no run in progress are refused, with exit 2", ctx do
      for argument <- ["--continue", "--abort"] do
        assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase", argument], ctx.wt)
        assert err =~ "vf rebase: no rebase run is in progress"
      end
    end

    test "a new run is refused while a run is in progress, and nothing moves", ctx do
      topic = conflict(ctx)
      assert %{code: 3} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err =~ "a run of rebase is in progress: continue it with vf rebase --continue"
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
    end

    test "an argument other than --continue or --abort is a usage error, and nothing is recorded",
         ctx do
      _setup_batches = TestRepo.last_batch()

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase", "--squash"], ctx.wt)
      assert err =~ "vf rebase: rebase takes no argument, or --continue or --abort"
      assert TestRepo.last_batch() == nil
    end

    test "only a topic branch is rebased: dev is refused, and nothing moves", ctx do
      %{dir: dir} = ctx
      dev = TestRepo.tip(dir, "dev")

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], dir)
      assert err == "vf rebase: dev is not a topic branch\n"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a detached HEAD is refused", ctx do
      :ok = Wrapper.detach(TestRepo.handle(ctx.wt), TestRepo.head(ctx.wt))

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err == "vf rebase: HEAD is detached: check out a branch first\n"
    end

    test "a topic with no recorded base is refused", ctx do
      TestRepo.unset_config(ctx.dir, "gitflow.branch.feature/x.base")

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err == "vf rebase: feature/x has no base to rebase onto\n"
    end

    test "a base that does not exist is refused before anything moves", ctx do
      TestRepo.set_config(ctx.dir, "gitflow.branch.feature/x.base", "absent")
      topic = TestRepo.tip(ctx.dir, "feature/x")

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err == "vf rebase: there is no branch absent\n"
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
    end

    test "a rebase that git refuses, over a dirty worktree, is a failed run that changes nothing",
         ctx do
      topic = TestRepo.commit_file(ctx.wt, "topic.txt", "topic\n", "topic work")
      TestRepo.commit_file(ctx.dir, "dev.txt", "dev\n", "dev work")
      File.write!(Path.join(ctx.wt, "topic.txt"), "uncommitted\n")

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err =~ "vf rebase: could not rebase: exit"
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(ctx.dir))
    end

    test "a state file that is corrupt is refused, and nothing moves", ctx do
      %{topic: topic} = diverge(ctx)
      File.write!(TestRepo.state_file(ctx.dir), "{not json")

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      assert err =~ "the state of the composite run is corrupt"
      assert TestRepo.tip(ctx.dir, "feature/x") == topic
    end

    test "--continue with a rebase that is no longer in progress is refused, and the state is kept",
         ctx do
      conflict(ctx)
      assert %{code: 3} = TestRepo.run(Rebase, ["rebase"], ctx.wt)
      :ok = Wrapper.rebase_abort(TestRepo.handle(ctx.wt))

      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase", "--continue"], ctx.wt)
      assert err =~ "the rebase is no longer in progress: run vf rebase --abort"
      assert File.exists?(TestRepo.state_file(ctx.dir))
    end
  end

  describe "the attestation remap" do
    test "an attested commit that was replayed gets a copy on its new commit, which names it",
         ctx do
      %{topic: topic} = diverge(ctx)
      TestRepo.attest(ctx.dir, topic, "evt-attest")

      assert %{code: 0} = TestRepo.run(Rebase, ["rebase"], ctx.wt)

      moved = TestRepo.tip(ctx.dir, "feature/x")
      assert [copy] = TestRepo.attestations(ctx.dir, moved)
      assert copy.rebased_from == topic
      assert copy.content_changed == false
      assert copy.event_id == "evt-attest"
      assert [_original] = TestRepo.attestations(ctx.dir, topic)
    end

    test "a commit the rebase dropped, because its change is already upstream, is paired by patch id",
         ctx do
      %{dir: dir, wt: wt} = ctx
      first = TestRepo.commit_file(wt, "a.txt", "a\n", "first")
      TestRepo.commit_file(wt, "same.txt", "same\n", "second")
      TestRepo.commit_file(dir, "same.txt", "same\n", "upstream the same change")
      TestRepo.attest(dir, first, "evt-first")

      assert %{code: 0} = TestRepo.run(Rebase, ["rebase"], wt)

      moved = TestRepo.tip(dir, "feature/x")
      assert [copy] = TestRepo.attestations(dir, moved)
      assert copy.rebased_from == first
    end

    test "a remap that stops keeps the state; --continue finishes it, and abort is then refused",
         ctx do
      %{topic: topic} = diverge(ctx)
      TestRepo.attest(ctx.dir, topic, "evt-attest")

      rule = fn fun, _args ->
        if fun == :notes_add, do: {:return, {:error, {:failed, 1, "boom"}}}, else: :pass
      end

      cx = TestRepo.cx(ctx.wt, ["rebase"], backend: Vf.Composite.FaultyBackend, fail: rule)

      assert {:ok, cx} = Rebase.preflight(cx)
      assert {:ok, :stopped, _cx} = Rebase.act(cx)

      assert {:ok, %State{status: {:stopped, :remap, _}}} = State.read(TestRepo.repo(ctx.dir))
      assert %{code: 2, err: err} = TestRepo.run(Rebase, ["rebase", "--abort"], ctx.wt)
      assert err =~ "the rebase finished, so abort cannot undo it"

      assert %{code: 0} = TestRepo.run(Rebase, ["rebase", "--continue"], ctx.wt)
      assert [_copy] = TestRepo.attestations(ctx.dir, TestRepo.tip(ctx.dir, "feature/x"))
    end
  end
end
