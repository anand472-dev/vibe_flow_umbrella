defmodule Vf.Flow.FaultsTest do
  @moduledoc """
  A git call that fails at any point of a verb is returned as an error, and never raised. Each case
  stops one verb at one call, with `Vf.Flow.FaultyBackend`, and checks that the result is an error.
  """

  use ExUnit.Case, async: true

  alias Vf.Flow.{
    Delete,
    FaultRules,
    FaultyBackend,
    Init,
    Log,
    Promote,
    Rename,
    Start,
    Status,
    TestRepo
  }

  setup do
    %{scratch: TestRepo.scratch()}
  end

  # A case is {name, action, argv, repository, rule}. The repository is a copy of the template named:
  # :plain (no init), :plain_master (init's master exists, dev does not), :empty (no commit), :rich
  # (initialized, with a topic and a tag), :rich_dirty (rich, with a change in the worktree) or
  # :rich_unmerged (rich, with the topic `feature/gone` checked out in a worktree and one commit that
  # dev does not have). A rule is data, built by `rule/1`.

  @cases [
    {"init: a settings write", Init, ["init"], :plain, {:config_set, "gitflow.initialized"}},
    {"init: the hooks lookup", Init, ["init"], :plain,
     {:run_error, ["rev-parse", "--git-path", "hooks"]}},
    {"init: the create of master", Init, ["init"], :plain, {:callback, :ref_commit}},
    {"init: the exclude lookup", Init, ["init"], :plain,
     {:run_status, ["rev-parse", "--git-path", "info/exclude"]}},
    {"init: the HEAD lookup", Init, ["init"], :plain, {:run_status, ["rev-parse", "--verify"]}},
    {"init: the create of dev", Init, ["init"], :plain_master, {:callback, :ref_commit}},
    {"init: the master read", Init, ["init"], :plain, {:callback, :refs}},
    {"init: the dev read", Init, ["init"], :plain_master, {:ref_read, "refs/heads/dev"}},
    {"init: the root commit of an empty repository", Init, ["init"], :empty,
     {:callback, :commit_index}},
    {"init: pointing HEAD at master", Init, ["init"], :empty, {:run_status, ["symbolic-ref"]}},
    {"start: the branch transaction", Start, ["start", "feature/new"], :rich,
     {:callback, :ref_commit}},
    {"start: the branch transaction opens", Start, ["start", "feature/new"], :rich,
     {:callback, :ref_tx}},
    {"start: the branch listing", Start, ["start", "feature/new"], :rich, {:callback, :refs}},
    {"start: the start point read", Start, ["start", "feature/new"], :rich,
     {:ref_read, "refs/heads/dev"}},
    {"start: the base key", Start, ["start", "feature/new"], :rich, {:config_set, ".base"}},
    {"start: the worktree lookup", Start, ["start", "feature/new"], :rich,
     {:run_status, ["rev-parse", "--git-path"]}},
    {"start: the worktree exclude", Start, ["start", "feature/new"], :rich,
     {:run_status, ["rev-parse", "--git-path", "info/exclude"]}},
    {"start: the worktree", Start, ["start", "feature/new"], :rich,
     {:run_status, ["worktree", "add"]}},
    {"start: the tags of a release", Start, ["start", "release"], :rich,
     {:run_status, ["tag", "--merged"]}},
    {"start: the carried diff", Start, ["start", "feature/new", "--carry"], :rich,
     {:run_status, ["diff"]}},
    {"start: a carried change that will not apply", Start, ["start", "feature/new", "--carry"],
     :rich_dirty, {:run_status, ["apply"]}},
    {"start: the reset of the source", Start, ["start", "feature/new", "--carry"], :rich_dirty,
     {:run_status, ["reset"]}},
    {"delete: the branch read", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:ref_read, "refs/heads/feature/gone"}},
    {"delete: the worktree listing", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:callback, :worktrees}},
    {"delete: the HEAD read", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:callback, :head}},
    {"delete: the merge check", Delete, ["delete", "feature/gone"], :rich_unmerged,
     {:callback, :is_ancestor}},
    {"delete: the commit count", Delete, ["delete", "feature/gone"], :rich_unmerged,
     {:callback, :log_range}},
    {"delete: the worktree removal", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:run_status, ["worktree", "remove"]}},
    {"delete: the branch transaction", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:callback, :ref_delete}},
    {"delete: the key removal", Delete, ["delete", "feature/gone", "-f"], :rich_unmerged,
     {:run_status, ["config", "--local", "--unset-all"]}},
    {"rename: the branch transaction", Rename, ["rename", "feature/x-y", "feature/x-z"], :rich,
     {:callback, :ref_update}},
    {"rename: the branch read", Rename, ["rename", "feature/x-y", "feature/x-z"], :rich,
     {:ref_read, "refs/heads/feature/x-y"}},
    {"rename: the target read", Rename, ["rename", "feature/x-y", "feature/x-z"], :rich,
     {:ref_read, "refs/heads/feature/x-z"}},
    {"rename: the worktree listing", Rename, ["rename", "feature/x-y", "feature/x-z"], :rich,
     {:callback, :worktrees}},
    {"rename: the setting of the new key", Rename, ["rename", "feature/x-y", "feature/x-z"],
     :rich, {:config_set, ".vfstartedat"}},
    {"rename: the removal of the old key", Rename, ["rename", "feature/x-y", "feature/x-z"],
     :rich, {:run_status, ["config", "--local", "--unset-all"]}},
    {"status: the settings read", Status, ["status"], :rich, {:callback, :config_list}},
    {"log: the commit listing", Log, ["log"], :rich, {:callback, :log_range}},
    {"log: the branch listing", Log, ["log"], :rich, {:callback, :refs}},
    {"log: the settings read", Log, ["log"], :rich, {:callback, :config_list}},
    {"promote: the fast-forward check", Promote, ["promote"], :rich, {:callback, :is_ancestor}},
    {"promote: the branch read", Promote, ["promote"], :rich, {:ref_read, "refs/heads/master"}},
    {"promote: the worktree listing", Promote, ["promote"], :rich, {:callback, :worktrees}},
    {"promote: the ref transaction", Promote, ["promote"], :rich, {:callback, :ref_commit}}
  ]

  for {name, _action, _argv, _repository, _rule} <- @cases do
    @tag fault_case: name
    test name, %{scratch: scratch} = context do
      {_name, action, argv, repository, rule} =
        Enum.find(@cases, &(elem(&1, 0) == context.fault_case))

      dir = repo_for(repository, scratch, context.fault_case)
      cx = TestRepo.cx(dir, argv, fail: rule(rule), backend: FaultyBackend)

      assert {:error, {tag, message}} = TestRepo.act(action, cx)
      assert tag in [:failed, :usage, :refused]
      assert is_binary(message)
    end
  end

  defp rule({:config_set, suffix}), do: FaultRules.config_set(suffix)
  defp rule({:run_status, prefix}), do: FaultRules.run_status(prefix)
  defp rule({:run_error, prefix}), do: FaultRules.run_error(prefix)
  defp rule({:callback, fun}), do: FaultRules.callback(fun)
  defp rule({:ref_read, pattern}), do: FaultRules.ref_read(pattern)

  defp repo_for(:plain, scratch, name), do: TestRepo.plain(TestRepo.fresh(scratch, slug(name)))

  defp repo_for(:plain_master, scratch, name) do
    dir = TestRepo.plain(TestRepo.fresh(scratch, slug(name)))
    :ok = TestRepo.update_ref(dir, "master", TestRepo.tip(dir, "main"), :absent)
    dir
  end

  defp repo_for(:empty, scratch, name), do: TestRepo.empty(TestRepo.fresh(scratch, slug(name)))
  defp repo_for(:rich, scratch, name), do: TestRepo.rich(TestRepo.fresh(scratch, slug(name)))

  defp repo_for(:rich_dirty, scratch, name) do
    dir = TestRepo.rich(TestRepo.fresh(scratch, slug(name)))
    File.write!(Path.join(dir, "README.md"), "changed\n")
    dir
  end

  defp repo_for(:rich_unmerged, scratch, name) do
    dir = TestRepo.rich(TestRepo.fresh(scratch, slug(name)))
    assert %{code: 0} = TestRepo.run(Start, ["start", "feature/gone"], dir)
    TestRepo.commit_on(dir, "feature/gone", "abandoned work")
    dir
  end

  defp slug(name), do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-")
end
