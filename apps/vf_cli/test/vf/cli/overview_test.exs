defmodule Vf.CLI.OverviewTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.{FakeFlowBackend, Overview}

  @env %{}

  setup do
    root = repo()
    set_config!(root, "gitflow.branch.master.type", "base")
    set_config!(root, "gitflow.branch.dev.type", "base")
    set_config!(root, "gitflow.branch.dev.parent", "master")
    set_config!(root, "gitflow.branch.feature.type", "topic")
    set_config!(root, "gitflow.branch.feature.prefix", "feature/")
    set_config!(root, "gitflow.branch.feature.parent", "dev")
    git!(root, ["branch", "dev"])
    git!(root, ["branch", "feature/x"])

    worktree = tmp("worktree")
    git!(root, ["worktree", "add", worktree, "feature/x"])

    %{root: root, worktree: worktree}
  end

  defp overview(root), do: Overview.run([], root, @env, backend: FakeFlowBackend)

  test "lists the bases and the topics, each with its parent and its worktree", ctx do
    assert {0, out, ""} = overview(ctx.root)

    assert out == """
           bases
             dev     parent master  worktree -
             master  parent -  worktree #{real(ctx.root)}
           topics
             feature/x  parent dev  worktree #{real(ctx.worktree)}
           """
  end

  test "a repository with no topic branch says none under topics", ctx do
    git!(ctx.root, ["config", "--local", "--unset", "gitflow.branch.feature.type"])

    assert {0, out, ""} = overview(ctx.root)
    assert String.ends_with?(out, "topics\n  none\n")
  end

  test "other gitflow keys of a branch do not change the listing", ctx do
    set_config!(ctx.root, "gitflow.branch.dev.autoupdate", "true")

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "  feature/x  parent dev  worktree #{real(ctx.worktree)}\n"
  end

  test "the same listing comes from the default model when the model cannot be read", ctx do
    Process.put(:failing, [:config_list])

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "  dev     parent master  worktree -\n"
    assert out =~ "  feature/x  parent dev  worktree #{real(ctx.worktree)}\n"
  end

  test "outside a repository is reported on stderr, with exit 1" do
    assert Overview.run([], tmp("outside"), @env, backend: FakeFlowBackend) ==
             {1, "", "vf overview: not inside a git repository\n"}
  end

  test "any argument is a usage error with exit 2" do
    assert Overview.run(["--all"], tmp("outside"), @env) == {2, "", "vf overview: takes no arguments\n"}
  end

  test "a failed branch listing is reported with exit 1", ctx do
    Process.put(:failing, [:refs])

    assert overview(ctx.root) ==
             {1, "", "vf overview: git could not list the branches: :boom\n"}
  end

  test "a failed worktree listing is reported with exit 1", ctx do
    Process.put(:failing, [:worktrees])

    assert overview(ctx.root) ==
             {1, "", "vf overview: git could not list the worktrees: :boom\n"}
  end

  test "a failed repository check is reported as outside a repository", ctx do
    Process.put(:failing, [:root])

    assert overview(ctx.root) == {1, "", "vf overview: not inside a git repository\n"}
  end

  defp real(path) do
    {out, 0} = System.cmd("pwd", ["-P"], cd: path)
    String.trim(out)
  end
end
