defmodule Vf.CLI.WorktreeTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.{FakeFlowBackend, Worktree}
  alias Vf.TestRepo

  setup do
    repo = TestRepo.copy(Path.join(tmp("worktree"), "repo"))
    linked = Path.join(tmp("linked"), "wt")
    detached = Path.join(tmp("detached"), "wt")

    TestRepo.git!(repo, ["worktree", "add", "-q", linked, "-b", "feature/x"])
    TestRepo.git!(repo, ["worktree", "add", "-q", "--detach", detached])

    %{repo: repo, linked: linked, detached: detached}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  defp run(cwd, argv \\ ["worktree"]), do: run_action(Worktree, argv, cwd, env())

  defp rows(out) do
    for line <- String.split(out, "\n", trim: true), do: String.split(line)
  end

  test "lists each worktree with its branch, or detached", ctx do
    assert {0, out, ""} = run(ctx.repo)

    assert Enum.sort(rows(out)) ==
             Enum.sort([
               [ctx.repo, "main"],
               [ctx.linked, "feature/x"],
               [ctx.detached, "detached"]
             ])
  end

  test "lists the same worktrees from a linked worktree", ctx do
    assert {0, out, ""} = run(ctx.linked)
    assert length(rows(out)) == 3
  end

  test "each path is padded to the widest path, and the branch follows it", ctx do
    assert {0, out, ""} = run(ctx.repo)

    width =
      ctx.repo
      |> String.length()
      |> max(String.length(ctx.linked))
      |> max(String.length(ctx.detached))

    for line <- String.split(out, "\n", trim: true) do
      [path | _] = String.split(line)
      assert String.length(line) >= width + 2
      assert String.slice(line, String.length(path), 2) == "  "
    end
  end

  test "a worktree whose directory is gone is listed as missing, and the list still succeeds",
       ctx do
    File.rm_rf!(ctx.detached)

    assert {0, out, ""} = run(ctx.repo)
    assert [ctx.detached, "missing"] in rows(out)
    assert [ctx.linked, "feature/x"] in rows(out)
  end

  test "outside a repository is refused with exit 2, before any listing", _ctx do
    assert run(tmp("outside")) == {2, "", "vf worktree: not in a git repository\n"}
  end

  test "any argument is a usage error with exit 2", ctx do
    assert run(ctx.repo, ["worktree", "add"]) == {2, "", "vf worktree: takes no arguments\n"}
  end

  test "a backend that refuses the listing is an error with exit 2", ctx do
    TestRepo.git!(ctx.repo, ["config", "--local", "vf.git.backend", "cli"])

    assert {2, "", "vf worktree: git could not read the worktrees: {:not_available, " <> _} =
             run(ctx.repo)
  end

  test "a failed branch read of a directory that is there is an error of the action", ctx do
    Process.put(:failing, [:head])

    assert {:error, {:git, "git could not read the branch of " <> rest}} =
             act_of(Worktree, ["worktree"], ctx.repo, env(), FakeFlowBackend)

    assert rest == "#{ctx.repo}: :boom"
  end

  test "a failed listing is an error of the action", ctx do
    Process.put(:failing, [:worktrees])

    assert act_of(Worktree, ["worktree"], ctx.repo, env(), FakeFlowBackend) ==
             {:error, {:git, "git could not read the worktrees: :boom"}}
  end
end
