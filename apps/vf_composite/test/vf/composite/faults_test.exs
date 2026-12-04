defmodule Vf.Composite.FaultsTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  alias Vf.Composite.{FaultyBackend, Rebase, State, Sync, TestRepo, Update}
  alias Vf.Flow.Init
  alias Vf.Git.Wrapper
  alias Vf.TestRepo.Tmp

  # One template, built once: an origin whose dev has a commit that the clone has not fetched, and a
  # clone with the flow set up, whose topic `feature/x` has a commit of its own and is checked out in the
  # main worktree. Each test copies the clone, so the tests are independent, and no test creates a worktree.
  setup_all do
    root = Tmp.dir("vf_composite_faults_")
    File.mkdir_p!(root)
    origin = TestRepo.init(Path.join(root, "origin"))
    {:ok, clone_path} = Wrapper.clone(TestRepo.handle(root), origin, Path.join(root, "clone"))
    clone = TestRepo.real(clone_path)
    # A clone takes no identity from the template, and CI has no global one.
    TestRepo.set_config(clone, "user.name", "vf test")
    TestRepo.set_config(clone, "user.email", "vf@example.invalid")
    assert %{code: 0} = TestRepo.run(Init, ["init"], clone)

    dev = TestRepo.tip(clone, "dev")
    TestRepo.move_branch(clone, "feature/x", dev, :absent)
    TestRepo.set_config(clone, "gitflow.branch.feature/x.base", "dev")
    :ok = Wrapper.switch(TestRepo.handle(clone), "feature/x")
    TestRepo.commit_file(clone, "topic.txt", "topic\n", "topic work")

    TestRepo.commit_file(origin, "remote.txt", "remote\n", "remote work")
    _batches = TestRepo.last_batch()
    %{template: clone}
  end

  setup %{template: template} do
    dir = Tmp.dir("vf_composite_fault_")
    File.cp_r!(template, dir)
    dir = TestRepo.real(dir)
    %{dir: dir}
  end

  describe "the plan" do
    test "a branch list that cannot be read refuses the run before anything moves", %{dir: dir} do
      topic = TestRepo.tip(dir, "feature/x")

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, fail(:refs))
      assert message =~ "could not list the branches"
      assert TestRepo.tip(dir, "feature/x") == topic
    end

    test "HEAD that cannot be read refuses the run", %{dir: dir} do
      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, fail(:head))
      assert message =~ "could not read HEAD"
    end

    test "settings that cannot be read refuse rebase and update", %{dir: dir} do
      for verb <- [Rebase, Update] do
        assert {:error, {:failed, message}} =
                 attempt(verb, [verb_name(verb)], dir, fail(:config_list))

        assert message =~ "could not read the repository settings"
      end
    end

    test "a state file that cannot be located refuses the run", %{dir: dir} do
      rule = fn fun, args ->
        if fun == :run and "--git-common-dir" in List.last(args),
          do: {:return, {:error, :boom}},
          else: :pass
      end

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, rule)
      assert message =~ "rev-parse --git-common-dir did not run"
    end
  end

  describe "the rebase" do
    test "a rebase that the backend cannot run fails the run, and leaves no state", %{dir: dir} do
      topic = TestRepo.tip(dir, "feature/x")
      dev_moves(dir)

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, fail(:rebase_start))
      assert message =~ "could not rebase"
      assert TestRepo.tip(dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "a state that cannot be written after a step is a failed write", %{dir: dir} do
      dev_moves(dir)
      state = TestRepo.state_file(dir)

      rule = fn fun, args ->
        if fun == :rebase_start, do: File.mkdir_p!(state)
        pass_through(fun, args)
      end

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, rule)
      assert message =~ "could not write the composite run"
    end

    test "a state that cannot be written as a temporary file is a failed write", %{dir: dir} do
      dev_moves(dir)
      File.mkdir_p!(TestRepo.state_file(dir) <> ".tmp")

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, no_fault())
      assert message =~ "could not write the composite run"
    end

    test "a conflict whose state cannot be written is a failed write, not a stop", %{dir: dir} do
      conflict(dir)
      state = TestRepo.state_file(dir)

      rule = fn fun, args ->
        if fun == :rebase_start do
          File.mkdir_p!(state)
          {:return, {:ok, :stopped}}
        else
          pass_through(fun, args)
        end
      end

      assert {:error, {:failed, message}} = attempt(Rebase, ["rebase"], dir, rule)
      assert message =~ "could not write the composite run"
    end

    test "--continue that the backend cannot run fails the run, and removes the state", %{
      dir: dir
    } do
      conflict(dir)
      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, no_fault())
      resolve(dir)

      assert {:error, {:failed, message}} =
               attempt(Rebase, ["rebase", "--continue"], dir, fail(:rebase_continue))

      assert message =~ "could not continue the rebase"
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "--continue whose state cannot tell whether the rebase is in progress is refused", %{
      dir: dir
    } do
      conflict(dir)
      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, no_fault())

      assert {:error, {:failed, message}} =
               attempt(Rebase, ["rebase", "--continue"], dir, fail(:head))

      assert message =~ "could not read HEAD"
      assert File.exists?(TestRepo.state_file(dir))
    end

    test "--abort that the backend cannot run keeps the state, so it can be run again", %{
      dir: dir
    } do
      conflict(dir)
      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, no_fault())

      assert {:error, {:failed, message}} =
               attempt(Rebase, ["rebase", "--abort"], dir, fail(:rebase_abort))

      assert message =~ "could not abort the rebase"
      assert File.exists?(TestRepo.state_file(dir))
    end

    test "--abort whose state cannot tell whether the rebase is in progress is refused", %{
      dir: dir
    } do
      conflict(dir)
      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, no_fault())

      assert {:error, {:failed, message}} =
               attempt(Rebase, ["rebase", "--abort"], dir, fail(:head))

      assert message =~ "could not read HEAD"
    end
  end

  describe "the sync" do
    test "a remote branch that cannot be read fails the run, and the base is not moved", %{
      dir: dir
    } do
      dev = TestRepo.tip(dir, "dev")

      rule = fn fun, args ->
        if fun == :refs and List.last(args) == "refs/remotes/origin/dev",
          do: {:return, {:error, :boom}},
          else: :pass
      end

      assert {:error, {:failed, message}} = attempt(Sync, ["sync"], dir, rule)
      assert message =~ "could not list the branches"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a checked-out worktree that cannot be listed fails the run", %{dir: dir} do
      dev = TestRepo.tip(dir, "dev")

      assert {:error, {:failed, message}} = attempt(Sync, ["sync"], dir, fail(:worktrees))
      assert message =~ "could not list the worktrees"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "an ancestry that cannot be read fails the run, and the base is not moved", %{dir: dir} do
      dev = TestRepo.tip(dir, "dev")

      assert {:error, {:failed, message}} = attempt(Sync, ["sync"], dir, fail(:is_ancestor))
      assert message =~ "could not compare two commits"
      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a base that cannot be moved fails the run, and nothing moves", %{dir: dir} do
      dev = TestRepo.tip(dir, "dev")
      topic = TestRepo.tip(dir, "feature/x")

      assert {:error, {:failed, message}} = attempt(Sync, ["sync"], dir, fail(:ref_commit))
      assert message =~ "could not move the branches"
      assert TestRepo.tip(dir, "dev") == dev
      assert TestRepo.tip(dir, "feature/x") == topic
    end

    test "a rebase that fails after the base moved undoes the move, and is refused as a failed run",
         %{dir: dir} do
      dev = TestRepo.tip(dir, "dev")

      assert {:error, {:failed, _message}} = attempt(Sync, ["sync"], dir, fail(:rebase_start))
      assert TestRepo.tip(dir, "dev") == dev
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "an undo that cannot move the base back is best effort: the run still fails, and its state is removed",
         %{dir: dir} do
      counter = counter()

      rule = fn fun, args ->
        case fun do
          :rebase_start ->
            {:return, {:error, :boom}}

          :ref_commit ->
            if counter.(:ref_commit) == 1,
              do: :pass,
              else: {:return, {:error, {:failed, 1, "boom"}}}

          _other ->
            pass_through(fun, args)
        end
      end

      assert {:error, {:failed, _message}} = attempt(Sync, ["sync"], dir, rule)
      refute File.exists?(TestRepo.state_file(dir))
    end

    test "an interrupted sync that had fast-forwarded dev is aborted back to the dev it had", %{
      dir: dir
    } do
      dev = TestRepo.tip(dir, "dev")
      topic = TestRepo.tip(dir, "feature/x")

      rule = fn fun, args ->
        if fun == :rebase_start, do: raise("interrupted"), else: pass_through(fun, args)
      end

      cx = TestRepo.cx(dir, ["sync"], backend: FaultyBackend, fail: rule)
      assert {:ok, cx} = Sync.preflight(cx)
      assert_raise RuntimeError, "interrupted", fn -> Sync.act(cx) end

      assert TestRepo.tip(dir, "dev") != dev
      assert {:ok, %State{status: :running, rebase: nil}} = State.read(TestRepo.repo(dir))

      cx = TestRepo.cx(dir, ["sync", "--abort"])
      assert {:ok, cx} = Sync.preflight(cx)
      assert {:ok, :pass, cx} = Sync.act(cx)

      assert IO.iodata_to_binary(cx.output) == "sync: aborted\n"
      assert TestRepo.tip(dir, "dev") == dev
      assert TestRepo.tip(dir, "feature/x") == topic
      refute File.exists?(TestRepo.state_file(dir))
    end
  end

  describe "the remap" do
    test "a rebase whose commits cannot be listed stops at the remap, and the state says so", %{
      dir: dir
    } do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail(:log_range))
      assert IO.iodata_to_binary(cx.output) =~ "could not list the commits"
      assert {:ok, %State{status: {:stopped, :remap, _}}} = State.read(TestRepo.repo(dir))
    end

    test "a commit that has no tree to read stops the remap", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      rule = fn fun, args ->
        if fun == :run and Enum.any?(List.last(args), &String.contains?(&1, "^{tree}")),
          do: {:return, {:error, :boom}},
          else: :pass
      end

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, rule)
      assert IO.iodata_to_binary(cx.output) =~ "rev-parse"
    end

    test "a patch that cannot be read stops the remap, for an attested commit", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, fail(:patch_id))
    end

    test "a patch that cannot be read stops the remap, when the rebase dropped a commit", %{
      dir: dir
    } do
      dropped_topic(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail(:patch_id))
      assert IO.iodata_to_binary(cx.output) =~ "could not read the patch"
    end

    test "a note that cannot be read stops the remap", %{dir: dir} do
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail(:notes_read))
      assert IO.iodata_to_binary(cx.output) =~ "could not read the attestations"
    end

    test "a note that cannot be staged stops the remap", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail(:ref_tx))
      assert IO.iodata_to_binary(cx.output) =~ "could not stage the remapped note"
    end

    test "a note whose commit fails is discarded, and the remap stops", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail_nth(:ref_commit, 2))
      assert IO.iodata_to_binary(cx.output) =~ "could not write the remapped note"
    end

    test "a note whose transaction cannot stage the new ref stops the remap", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail_nth(:ref_update, 2))
      assert IO.iodata_to_binary(cx.output) =~ "could not write the remapped note"
    end

    test "a note whose old ref cannot be deleted stops the remap", %{dir: dir} do
      attested_topic(dir)
      dev_moves(dir)

      assert {:ok, :stopped, cx} = attempt(Rebase, ["rebase"], dir, fail_nth(:ref_delete, 1))
      assert IO.iodata_to_binary(cx.output) =~ "could not write the remapped note"
    end

    test "a remap that stops after its first copy goes on from there, when run again", %{dir: dir} do
      attested_topic(dir, ["evt-1", "evt-2"])
      dev_moves(dir)

      rule = fn fun, args ->
        case {fun, args} do
          {:notes_add, [_handle, "refs/notes/vf-tmp/evt-2", _commit, _text]} ->
            {:return, {:error, {:failed, 1, "boom"}}}

          _other ->
            :pass
        end
      end

      assert {:ok, :stopped, _cx} = attempt(Rebase, ["rebase"], dir, rule)
      assert %{code: 0} = TestRepo.run(Rebase, ["rebase", "--continue"], dir)

      moved = TestRepo.tip(dir, "feature/x")

      assert Enum.sort(Enum.map(TestRepo.attestations(dir, moved), & &1.event_id)) == [
               "evt-1",
               "evt-2"
             ]
    end
  end

  # Runs the verb in `dir` with the backend rule, as the pipeline does: the preflight, then the act.
  defp attempt(verb, argv, dir, rule) do
    cx = TestRepo.cx(dir, argv, backend: FaultyBackend, fail: rule)

    case verb.preflight(cx) do
      {:ok, cx} -> verb.act(cx)
      error -> error
    end
  end

  defp verb_name(Rebase), do: "rebase"
  defp verb_name(Update), do: "update"

  defp no_fault, do: fn _fun, _args -> :pass end

  defp pass_through(_fun, _args), do: :pass

  defp fail(name),
    do: fn fun, _args -> if fun == name, do: {:return, {:error, :boom}}, else: :pass end

  # Fails the `nth` call of `name`, and lets every other call through.
  defp fail_nth(name, nth) do
    counter = counter()

    fn fun, _args ->
      cond do
        fun != name -> :pass
        counter.(name) == nth -> {:return, {:error, {:failed, 1, "boom"}}}
        true -> :pass
      end
    end
  end

  # A counter of the calls of each name, kept in the process that runs the verb.
  defp counter do
    fn name ->
      key = {__MODULE__, name}
      n = (Process.get(key) || 0) + 1
      Process.put(key, n)
      n
    end
  end

  # dev moves on, in a file the topic does not touch, so the rebase is clean.
  defp dev_moves(dir) do
    topic = TestRepo.tip(dir, "feature/x")
    :ok = Wrapper.switch(TestRepo.handle(dir), "dev")

    TestRepo.commit_file(
      dir,
      "dev-#{System.unique_integer([:positive])}.txt",
      "dev\n",
      "dev work"
    )

    :ok = Wrapper.switch(TestRepo.handle(dir), "feature/x")
    topic
  end

  # The topic and dev both change README.md, and the topic is checked out again afterwards.
  defp conflict(dir) do
    TestRepo.commit_file(dir, "README.md", "topic\n", "topic readme")
    :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
    TestRepo.commit_file(dir, "README.md", "dev\n", "dev readme")
    :ok = Wrapper.switch(TestRepo.handle(dir), "feature/x")
  end

  defp resolve(dir) do
    File.write!(Path.join(dir, "README.md"), "resolved\n")
    :ok = Wrapper.add(TestRepo.handle(dir), ["README.md"])
  end

  # The topic has the commits given by `events`, each attested, and dev is not changed.
  defp attested_topic(dir, events \\ ["evt-1"]) do
    topic = TestRepo.head(dir)
    for event <- events, do: TestRepo.attest(dir, topic, event)
    topic
  end

  # The topic has two commits, the second of which dev already has, so the rebase drops it.
  defp dropped_topic(dir) do
    :ok = Wrapper.switch(TestRepo.handle(dir), "dev")
    TestRepo.commit_file(dir, "same.txt", "same\n", "dev same change")
    :ok = Wrapper.switch(TestRepo.handle(dir), "feature/x")
    first = TestRepo.commit_file(dir, "a.txt", "a\n", "first")
    TestRepo.commit_file(dir, "same.txt", "same\n", "second")
    first
  end
end
