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

  # A commit with an identity, since the repository of `repo/0` has none configured.
  defp commit!(root, message) do
    git!(root, [
      "-c",
      "user.name=vf",
      "-c",
      "user.email=vf@example.invalid",
      "commit",
      "-q",
      "--no-gpg-sign",
      "--allow-empty",
      "-m",
      message
    ])
  end

  # A bare repository as the upstream of `master`, with `master` pushed and tracking it.
  defp with_upstream(root) do
    remote = Path.join(tmp("origin"), "origin.git")
    git!(Path.dirname(remote), ["init", "--bare", "-q", Path.basename(remote)])
    git!(root, ["remote", "add", "origin", remote])
    git!(root, ["push", "-q", "-u", "origin", "master"])
    remote
  end

  test "lists the bases and the topics, each with its parent and its worktree", ctx do
    assert {0, out, ""} = overview(ctx.root)

    assert out == """
           bases
             dev     parent master  worktree -
             master  parent -  worktree #{real(ctx.root)}
           topics
             feature/x  parent dev  worktree #{real(ctx.worktree)}
           branch
             master
           changes
             clean
           upstream
             no upstream
           """
  end

  test "a repository with no topic branch says none under topics", ctx do
    git!(ctx.root, ["config", "--local", "--unset", "gitflow.branch.feature.type"])

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "topics\n  none\nbranch\n  master\n"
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

  test "the changes are counted as staged, unstaged and untracked", ctx do
    # a.txt is staged and changed again, so it counts in both columns. b.txt is committed and changed.
    # c.txt is not tracked.
    write!(ctx.root, "b.txt", "b\n")
    git!(ctx.root, ["add", "b.txt"])
    commit!(ctx.root, "add b")
    write!(ctx.root, "b.txt", "changed\n")

    write!(ctx.root, "a.txt", "a\n")
    git!(ctx.root, ["add", "a.txt"])
    write!(ctx.root, "a.txt", "changed again\n")
    write!(ctx.root, "c.txt", "c\n")

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "changes\n  staged 1, unstaged 2, untracked 1\n"
  end

  test "a branch with an upstream reports the commits it is ahead and behind by", ctx do
    remote = with_upstream(ctx.root)
    commit!(ctx.root, "local")

    clone = Path.join(tmp("clone"), "clone")
    git!(Path.dirname(clone), ["clone", "-q", "-b", "master", remote, clone])
    commit!(clone, "remote")
    git!(clone, ["push", "-q", "origin", "master"])
    git!(ctx.root, ["fetch", "-q", "origin"])

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "upstream\n  ahead 1, behind 1\n"
  end

  test "a branch that is level with its upstream is ahead 0, behind 0", ctx do
    with_upstream(ctx.root)

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "upstream\n  ahead 0, behind 0\n"
  end

  test "a detached HEAD is detached, and has no upstream", ctx do
    git!(ctx.root, ["checkout", "-q", "--detach"])

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "branch\n  detached\n"
    assert out =~ "upstream\n  no upstream\n"
  end

  test "an upstream whose remote-tracking branch is gone is no upstream", ctx do
    with_upstream(ctx.root)
    git!(ctx.root, ["update-ref", "-d", "refs/remotes/origin/master"])

    assert {0, out, ""} = overview(ctx.root)
    assert out =~ "upstream\n  no upstream\n"
  end

  test "a repository with no commit has no repository sections, and exits 0 as before" do
    empty = tmp("empty")
    git!(empty, ["init", "-q", "-b", "master"])

    assert Overview.run([], empty, @env, backend: FakeFlowBackend) ==
             {0, "bases\n  none\ntopics\n  none\n", ""}
  end

  test "outside a repository is reported on stderr, with exit 1" do
    assert Overview.run([], tmp("outside"), @env, backend: FakeFlowBackend) ==
             {1, "", "vf overview: not inside a git repository\n"}
  end

  test "any argument is a usage error with exit 2" do
    assert Overview.run(["--all"], tmp("outside"), @env) ==
             {2, "", "vf overview: takes no arguments\n"}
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

  test "a failed branch read of the repository is reported with exit 1", ctx do
    Process.put(:failing, [:head])

    assert overview(ctx.root) == {1, "", "vf overview: git could not read the branch: :boom\n"}
  end

  test "a failed changes read of the repository is reported with exit 1", ctx do
    Process.put(:failing, [:status])

    assert overview(ctx.root) ==
             {1, "", "vf overview: git could not read the changes: :boom\n"}
  end

  test "a failed count of the commits ahead is reported with exit 1", ctx do
    with_upstream(ctx.root)
    Process.put(:failing, [:log_range])

    assert overview(ctx.root) ==
             {1, "", "vf overview: git could not read the commits ahead: :boom\n"}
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
