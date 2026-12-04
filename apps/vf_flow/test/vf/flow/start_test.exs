defmodule Vf.Flow.StartTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Start, TestRepo, TopicType}
  alias Vf.Git.Wrapper

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "FB-3" do
    test "start release without a version, with v1.2.0 on master, makes release/v1.3.0 from dev, parent master",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "rich"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "release"], dir)

      assert TestRepo.tip(dir, "release/v1.3.0") == TestRepo.tip(dir, "dev")
      assert topic(dir, "release/v1.3.0").parent == "master"

      assert TestRepo.config(dir, "^gitflow\\.branch\\.release/v1\\.3\\.0\\.base$") == [
               {"gitflow.branch.release/v1.3.0.base", "dev"}
             ]

      assert File.dir?(Path.join(dir, ".wt/release/v1.3.0"))
    end
  end

  describe "FB-4" do
    test "start hotfix makes a branch whose parent and start point are master", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "rich"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "hotfix"], dir)

      assert TestRepo.tip(dir, "hotfix/v1.2.1") == TestRepo.tip(dir, "master")
      type = topic(dir, "hotfix/v1.2.1")
      assert {type.parent, type.start_point} == {"master", "master"}
    end
  end

  describe "FB-5" do
    test "start feature/Bad_Name is a usage error, and creates nothing", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "rich"))

      assert {:error, {:usage, message}} =
               TestRepo.act(Start, TestRepo.cx(dir, ["start", "feature/Bad_Name"]))

      assert message =~ "does not match branches.name_pattern"

      assert %{code: 2, err: err} = TestRepo.run(Start, ["start", "feature/Bad_Name"], dir)
      assert err =~ "does not match branches.name_pattern"
      assert TestRepo.tip(dir, "feature/Bad_Name") == nil
      assert TestRepo.config(dir, "^gitflow\\.branch\\.feature/Bad") == []
      refute File.exists?(Path.join(dir, ".wt"))
      refute_received {:batch, _batch}
    end
  end

  describe "FB-6" do
    test "start --carry moves a dirty worktree's changes into the new worktree, and never stashes",
         %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "carry"))
      :ok = TestRepo.init!(dir)
      File.write!(Path.join(dir, "README.md"), "changed\n")

      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/carry", "--carry"], dir)

      assert File.read!(Path.join(dir, ".wt/feature/carry/README.md")) == "changed\n"
      assert File.read!(Path.join(dir, "README.md")) == "hello\n"
      assert {:ok, []} = Wrapper.refs(TestRepo.handle(dir), "refs/stash")
    end

    test "a carry of a clean worktree carries nothing", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "clean"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/clean", "--carry"], dir)

      assert File.read!(Path.join(dir, ".wt/feature/clean/README.md")) == "hello\n"
      assert Path.wildcard(Path.join(dir, ".git/vf-carry-*")) == []
    end

    test "a carry keeps staged changes staged, and removes its patch file", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "staged"))
      File.write!(Path.join(dir, "README.md"), "staged\n")
      :ok = Wrapper.add(TestRepo.handle(dir), ["README.md"])

      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/staged", "--carry"], dir)

      assert File.read!(Path.join(dir, ".wt/feature/staged/README.md")) == "staged\n"
      assert Path.wildcard(Path.join(dir, ".git/vf-carry-*")) == []
    end

    test "a carry that cannot write its patch file stops the start, and leaves nothing", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "patchfail"))
      File.write!(Path.join(dir, "README.md"), "changed\n")
      cx = TestRepo.cx(dir, ["start", "feature/patch", "--carry"])
      File.mkdir_p!(Path.join(dir, ".git/vf-carry-#{cx.event_id}.patch"))

      assert {:error, {:failed, message}} = TestRepo.act(Start, cx)
      assert message =~ "could not stage the carried changes"
      assert_clean_start(dir, "feature/patch")
    end

    test "a carry whose changes do not apply undoes the start, and keeps the changes", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "noapply"))
      File.write!(Path.join(dir, "README.md"), "changed\n")

      cx =
        TestRepo.cx(dir, ["start", "feature/noapply", "--carry"],
          fail: FaultRules.run_status(["apply"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Start, cx)
      assert message =~ "apply --index failed"
      assert_clean_start(dir, "feature/noapply")
      assert File.read!(Path.join(dir, "README.md")) == "changed\n"
    end

    test "a carry whose source cannot reset undoes the start, and keeps the changes in the source",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "noreset"))
      File.write!(Path.join(dir, "README.md"), "changed\n")

      cx =
        TestRepo.cx(dir, ["start", "feature/noreset", "--carry"],
          fail: FaultRules.run_status(["reset"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Start, cx)
      assert message =~ "reset --hard failed"
      assert_clean_start(dir, "feature/noreset")
      assert File.read!(Path.join(dir, "README.md")) == "changed\n"
    end

    test "a carry whose diff cannot run stops before anything moves", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "nodiff"))

      cx =
        TestRepo.cx(dir, ["start", "feature/nodiff", "--carry"],
          fail: FaultRules.run_error(["diff"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Start, cx)
      assert_clean_start(dir, "feature/nodiff")
    end
  end

  describe "FB-7" do
    test "a start that fails midway leaves no gitflow.branch key and no branch (inject)", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "midway"))

      cx =
        TestRepo.cx(dir, ["start", "feature/midway"],
          fail: FaultRules.config_set(".vfStartedAt"),
          backend: FaultyBackend
        )

      assert {:error, {:failed, _message}} = TestRepo.act(Start, cx)
      assert_clean_start(dir, "feature/midway")
    end

    test "a start whose worktree cannot be added leaves no key and no branch (inject)", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "nowt"))

      cx =
        TestRepo.cx(dir, ["start", "feature/nowt"],
          fail: FaultRules.run_status(["worktree", "add"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Start, cx)
      assert message =~ "worktree add failed"
      assert_clean_start(dir, "feature/nowt")
    end
  end

  describe "a start that completes" do
    test "it writes the base, instance and start keys, checks out a worktree, and records a start flow event",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "complete"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/new-one"], dir)

      keys = dir |> TestRepo.config("^gitflow\\.branch\\.feature/new-one\\.") |> Map.new()
      assert keys["gitflow.branch.feature/new-one.base"] == "dev"
      assert keys["gitflow.branch.feature/new-one.vfinstance"] != nil
      assert keys["gitflow.branch.feature/new-one.vfstartedat"] =~ ~r/^\d{4}-\d{2}-\d{2}T/

      assert {:ok, %{branch: "feature/new-one"}} =
               Wrapper.head(TestRepo.handle(Path.join(dir, ".wt/feature/new-one")))

      assert_received {:batch, batch}
      flow = Enum.find(batch, &(&1.kind == :flow))

      assert {:flow,
              %{op: :start, refs_changed: [%{name: "refs/heads/feature/new-one", old: nil}]}} =
               flow.data

      assert List.last(batch).kind == :command
    end

    test "a start of a branch that exists is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "exists"))

      assert %{code: 2, err: err} = TestRepo.run(Start, ["start", "feature/x-y"], dir)
      assert err =~ "branch feature/x-y already exists"
    end

    test "a start whose start point does not exist is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "nostart"))
      {:ok, tx} = Wrapper.ref_tx(TestRepo.handle(dir))
      {:ok, tx} = Wrapper.ref_delete(tx, "refs/heads/dev", TestRepo.tip(dir, "dev"))
      :ok = Wrapper.ref_commit(tx, "test: remove dev")

      assert {:error, {:refused, message}} =
               TestRepo.act(Start, TestRepo.cx(dir, ["start", "feature/nostart"]))

      assert message == "the start point dev does not exist"
    end

    test "a release with an explicit version is named by that version", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "explicit"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "release/v2.0.0"], dir)
      assert TestRepo.tip(dir, "release/v2.0.0") == TestRepo.tip(dir, "dev")
    end

    test "a release whose version does not match the policy is a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "badversion"))

      assert %{code: 2, err: err} = TestRepo.run(Start, ["start", "release/2.0"], dir)
      assert err =~ "does not match branches.version_pattern"
    end
  end

  describe "the VF_CD file" do
    test "with VF_CD set, the file holds the new worktree's path, with no newline, and the start succeeds",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-set"))
      cd = empty_file(scratch, "cd")

      assert %{code: 0} =
               TestRepo.run(Start, ["start", "feature/cd-set"], dir, env: %{"VF_CD" => cd})

      assert File.read!(cd) == Path.join(dir, ".wt/feature/cd-set")
      assert File.dir?(File.read!(cd))
    end

    test "with VF_CD unset, the start writes no file", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-unset"))

      assert %{code: 0} = TestRepo.run(Start, ["start", "feature/cd-unset"], dir)

      assert File.dir?(Path.join(dir, ".wt/feature/cd-unset"))
      assert File.ls!(scratch) == ["cd-unset"]
    end

    test "with VF_CD empty, it is read as unset, and the start succeeds", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-empty"))

      assert %{code: 0} =
               TestRepo.run(Start, ["start", "feature/cd-empty"], dir, env: %{"VF_CD" => ""})

      assert File.dir?(Path.join(dir, ".wt/feature/cd-empty"))
    end

    test "a refused start writes nothing to the file", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-refused"))
      cd = empty_file(scratch, "cd")

      assert %{code: 2, err: err} =
               TestRepo.run(Start, ["start", "feature/x-y"], dir, env: %{"VF_CD" => cd})

      assert err =~ "branch feature/x-y already exists"
      assert File.read!(cd) == ""
    end

    test "a start that fails after its worktree is added writes nothing, and undoes the start", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-failed"))
      cd = empty_file(scratch, "cd")
      File.write!(Path.join(dir, "README.md"), "changed\n")

      cx =
        TestRepo.cx(dir, ["start", "feature/cd-failed", "--carry"],
          env: %{"VF_CD" => cd},
          fail: FaultRules.run_status(["apply"]),
          backend: FaultyBackend
        )

      assert {:error, {:failed, message}} = TestRepo.act(Start, cx)
      assert message =~ "apply --index failed"
      assert File.read!(cd) == ""
      assert_clean_start(dir, "feature/cd-failed")
    end

    test "a file that cannot be written undoes the start, and the error names the write", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cd-nowrite"))
      cd = Path.join([scratch, "missing", "cd"])

      assert %{code: 2, err: err} =
               TestRepo.run(Start, ["start", "feature/cd-nowrite"], dir, env: %{"VF_CD" => cd})

      assert err =~ "could not write the worktree path"
      assert_clean_start(dir, "feature/cd-nowrite")
    end
  end

  describe "arguments and state" do
    test "start with no reference, or with extra words, is a usage error", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))

      assert {:error, {:usage, _}} = TestRepo.act(Start, TestRepo.cx(dir, ["start"]))

      assert {:error, {:usage, _}} =
               TestRepo.act(Start, TestRepo.cx(dir, ["start", "feature/a-b", "extra"]))

      assert {:error, {:usage, _}} =
               TestRepo.act(Start, TestRepo.cx(dir, ["start", "feature/a-b", "--force"]))
    end

    test "start refuses a repository that vf init has not set up", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "uninit"))

      assert %{code: 2, err: err} = TestRepo.run(Start, ["start", "feature/a-b"], dir)
      assert err =~ "not initialized"
    end
  end

  defp topic(dir, branch), do: TopicType.for_branch(TestRepo.model(dir).types, branch)

  defp empty_file(scratch, name) do
    path = Path.join(scratch, name)
    File.write!(path, "")
    path
  end

  defp assert_clean_start(dir, branch) do
    assert TestRepo.tip(dir, branch) == nil
    assert TestRepo.config(dir, "^gitflow\\.branch\\.#{Regex.escape(branch)}\\.") == []
    refute File.dir?(Path.join([dir, ".wt", branch]))
  end
end
