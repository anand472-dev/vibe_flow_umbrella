defmodule Vf.CLI.UnstageTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.{FakeFlowBackend, Unstage}
  alias Vf.TestRepo

  setup do
    %{repo: TestRepo.copy(Path.join(tmp("unstage"), "repo"))}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  defp run(cwd, argv), do: run_action(Unstage, argv, cwd, env())

  defp staged(repo) do
    repo |> TestRepo.git!(["diff", "--cached", "--name-only"]) |> String.split("\n", trim: true)
  end

  # Writes a file and stages it, so there is something in the index to take out.
  defp staged_file!(repo, name) do
    File.write!(Path.join(repo, name), "x\n")
    TestRepo.git!(repo, ["add", name])
  end

  test "takes the path out of the index, and the working tree keeps the file", ctx do
    staged_file!(ctx.repo, "new.txt")

    assert {0, "", ""} = run(ctx.repo, ["unstage", "new.txt"])
    assert staged(ctx.repo) == []
    assert File.read!(Path.join(ctx.repo, "new.txt")) == "x\n"
    assert_received {:batch, [%{kind: :trace}, %{kind: :command}]}
  end

  test "takes out every path that is given", ctx do
    staged_file!(ctx.repo, "a.txt")
    staged_file!(ctx.repo, "b.txt")

    assert {0, "", ""} = run(ctx.repo, ["unstage", "a.txt", "b.txt"])
    assert staged(ctx.repo) == []
  end

  test "no path is a usage error, with exit 2, and nothing is recorded", ctx do
    staged_file!(ctx.repo, "new.txt")

    assert run(ctx.repo, ["unstage"]) == {2, "", "vf unstage: usage: unstage PATH...\n"}
    assert staged(ctx.repo) == ["new.txt"]
    refute_received {:batch, _batch}
  end

  test "an index that git cannot lock exits 2, and the failed run is recorded", ctx do
    staged_file!(ctx.repo, "new.txt")
    File.write!(Path.join([ctx.repo, ".git", "index.lock"]), "")

    assert {2, "", err} = run(ctx.repo, ["unstage", "new.txt"])
    assert err =~ "vf unstage: git could not unstage the paths: exit 128: fatal: Unable to create"

    assert_received {:batch, [_trace, %{data: {:command, %{result: :error, exit_code: 2}}}]}
  end

  test "a backend error is refused with exit 2, and the message names the term", ctx do
    Process.put(:failing, [:unstage])

    assert act_of(Unstage, ["unstage", "x"], ctx.repo, env(), FakeFlowBackend) ==
             {:error, {:failed, "git could not unstage the paths: :boom"}}
  end

  test "outside a repository is refused with exit 2", _ctx do
    assert run(tmp("outside"), ["unstage", "x"]) ==
             {2, "", "vf unstage: not in a git repository\n"}

    refute_received {:batch, _batch}
  end
end
