defmodule Vf.Flow.InitTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FlowConfig, Init, TestRepo, TopicType}
  alias Vf.Git.Wrapper

  @topic_keys ~w(type prefix parent startpoint tag worktreepath)

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "FB-1" do
    test "init in an empty repository creates master and dev, and writes the gitflow keys", %{
      scratch: scratch
    } do
      dir = TestRepo.empty(TestRepo.fresh(scratch, "empty"))

      assert %{code: 0, err: ""} = TestRepo.run(Init, ["init"], dir)

      master = TestRepo.tip(dir, "master")
      assert is_binary(master)
      assert TestRepo.tip(dir, "dev") == master
      assert {:ok, %{branch: "master"}} = Wrapper.head(TestRepo.handle(dir))

      keys = dir |> TestRepo.config("^gitflow\\.") |> Enum.map(&elem(&1, 0)) |> Enum.sort()
      assert keys == expected_keys()

      assert TestRepo.model(dir) == %FlowConfig{
               initialized: true,
               base: :dev,
               types: TopicType.topic_types()
             }
    end

    test "init in a repository with a commit starts master and dev at its HEAD", %{
      scratch: scratch
    } do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "plain"))
      head = TestRepo.tip(dir, "main")

      assert %{code: 0} = TestRepo.run(Init, ["init"], dir)

      assert TestRepo.tip(dir, "master") == head
      assert TestRepo.tip(dir, "dev") == head
      assert {:ok, %{branch: "main"}} = Wrapper.head(TestRepo.handle(dir))
    end

    test "init writes the settings and excludes the worktree directory", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "settings"))

      assert %{code: 0} = TestRepo.run(Init, ["init"], dir)

      assert TestRepo.config(dir, "^core\\.logallrefupdates$") == [
               {"core.logallrefupdates", "always"}
             ]

      assert TestRepo.config(dir, "^vf\\.namespace$") == []

      assert TestRepo.config(dir, "^gitflow\\.branch\\.dev\\.autoupdate$") == [
               {"gitflow.branch.dev.autoupdate", "true"}
             ]

      assert dir |> Path.join(".git/info/exclude") |> File.read!() =~ ".wt/\n"
    end

    test "init again keeps the branches it has, and writes the same keys", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "again"))
      assert %{code: 0} = TestRepo.run(Init, ["init"], dir)
      before = {TestRepo.tip(dir, "master"), TestRepo.tip(dir, "dev")}

      assert %{code: 0} = TestRepo.run(Init, ["init"], dir)

      assert {TestRepo.tip(dir, "master"), TestRepo.tip(dir, "dev")} == before
      assert TestRepo.model(dir).initialized
    end

    test "a master that exists is kept, and dev starts at it", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "master"))
      head = TestRepo.tip(dir, "main")
      :ok = TestRepo.update_ref(dir, "master", head, :absent)
      TestRepo.commit_file(dir, "two.txt", "2\n", "second")

      assert %{code: 0} = TestRepo.run(Init, ["init"], dir)

      assert TestRepo.tip(dir, "master") == head
      assert TestRepo.tip(dir, "dev") == head
    end

    test "with branches.linear off, dev has no downstream strategy", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "nonlinear"))
      policy = %{"branches.linear" => {:bool, false}}

      assert %{code: 0} = TestRepo.run(Init, ["init"], dir, policy: TestRepo.policy(policy))

      assert TestRepo.config(dir, "^gitflow\\.branch\\.dev\\.downstreamstrategy$") == []
    end
  end

  describe "FB-2" do
    test "init in a repository with hooks warns, and runs none of them", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "hooked"))
      marker = Path.join(dir, "hook-ran")

      for name <- ["pre-commit", "post-checkout"] do
        hook = Path.join([dir, ".git", "hooks", name])
        File.write!(hook, "#!/bin/sh\ntouch \"#{marker}\"\n")
        File.chmod!(hook, 0o755)
      end

      %{code: 0, err: err} = TestRepo.run(Init, ["init"], dir)

      assert err ==
               "WARN hooks exist (post-checkout, pre-commit): vf init does not run them or install its own\n"

      refute File.exists?(marker)
      assert TestRepo.model(dir).initialized
    end

    test "the sample hooks of a new repository are not a warning", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "samples"))

      assert %{code: 0, err: ""} = TestRepo.run(Init, ["init"], dir)
    end

    test "a repository with no hooks directory gives no warning", %{scratch: scratch} do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "nohooks"))
      File.rm_rf!(Path.join(dir, ".git/hooks"))

      assert %{code: 0, err: ""} = TestRepo.run(Init, ["init"], dir)
    end
  end

  describe "FB-15" do
    test "init --namespace acme sets vf.namespace, and a plain init sets none", %{
      scratch: scratch
    } do
      named = TestRepo.plain(TestRepo.fresh(scratch, "named"))
      plain = TestRepo.plain(TestRepo.fresh(scratch, "plain"))

      assert %{code: 0} = TestRepo.run(Init, ["init", "--namespace", "acme"], named)
      assert %{code: 0} = TestRepo.run(Init, ["init"], plain)

      assert TestRepo.config(named, "^vf\\.namespace$") == [{"vf.namespace", "acme"}]
      assert TestRepo.config(plain, "^vf\\.namespace$") == []
    end
  end

  describe "the start of master" do
    test "master starts at the commit of the remote's HEAD, when no local branch has its name", %{
      scratch: scratch
    } do
      source = TestRepo.plain(TestRepo.fresh(scratch, "source"))
      Vf.TestRepo.git!(source, ["branch", "dev"])
      TestRepo.commit_on(source, "dev", "work on dev")
      remote = Path.join(scratch, "remote.git")
      Vf.TestRepo.git!(scratch, ["clone", "--bare", "-q", source, remote])

      dest = TestRepo.fresh(scratch, "cloned")
      assert {:ok, _dest} = Wrapper.clone(TestRepo.handle(scratch), remote, dest)
      :ok = Wrapper.switch(TestRepo.handle(dest), "dev")
      Vf.TestRepo.git!(dest, ["branch", "-D", "main"])
      assert TestRepo.tip(dest, "main") == nil

      assert %{code: 0} = TestRepo.run(Init, ["init"], dest)

      assert TestRepo.tip(dest, "master") == TestRepo.tip(source, "main")
      assert TestRepo.tip(dest, "dev") == TestRepo.tip(source, "dev")
    end
  end

  describe "arguments" do
    test "an argument init does not take is a usage error, and nothing is written", %{
      scratch: scratch
    } do
      dir = TestRepo.plain(TestRepo.fresh(scratch, "args"))

      assert %{code: 2, err: err} = TestRepo.run(Init, ["init", "extra"], dir)
      assert err =~ "init takes no arguments"
      assert TestRepo.config(dir, "^gitflow\\.") == []
      assert {:error, {:usage, _}} = TestRepo.act(Init, TestRepo.cx(dir, ["init", "--namespace"]))

      assert {:error, {:usage, _}} =
               TestRepo.act(Init, TestRepo.cx(dir, ["init", "--namespace", ""]))
    end
  end

  defp expected_keys do
    fixed =
      ~w(gitflow.base gitflow.initialized gitflow.branch.dev.autoupdate gitflow.branch.dev.downstreamstrategy
      gitflow.branch.dev.parent gitflow.branch.dev.type gitflow.branch.master.type)

    types =
      for type <- TopicType.topic_types(),
          field <- @topic_keys,
          do: "gitflow.branch.#{type.name}.#{field}"

    Enum.sort(fixed ++ types)
  end
end
