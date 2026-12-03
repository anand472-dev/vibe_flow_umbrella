defmodule Vf.CLI.AddTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.{Add, FakeFlowBackend}
  alias Vf.TestRepo

  setup do
    %{repo: TestRepo.copy(Path.join(tmp("add"), "repo"))}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  defp run(cwd, argv), do: run_action(Add, argv, cwd, env())

  defp write!(repo, name), do: File.write!(Path.join(repo, name), "x\n")

  defp staged(repo) do
    repo |> TestRepo.git!(["diff", "--cached", "--name-only"]) |> String.split("\n", trim: true)
  end

  test "stages the path, and the run records a trace and a command", ctx do
    write!(ctx.repo, "new.txt")

    assert {0, "", ""} = run(ctx.repo, ["add", "new.txt"])
    assert staged(ctx.repo) == ["new.txt"]
    assert_received {:batch, [%{kind: :trace}, %{kind: :command}]}
  end

  test "stages every path that is given, and leaves the working tree as it is", ctx do
    write!(ctx.repo, "a.txt")
    write!(ctx.repo, "b.txt")

    assert {0, "", ""} = run(ctx.repo, ["add", "a.txt", "b.txt"])
    assert staged(ctx.repo) == ["a.txt", "b.txt"]
    assert File.read!(Path.join(ctx.repo, "a.txt")) == "x\n"
  end

  test "a path that git cannot stage exits 2, and the failed run is recorded", ctx do
    assert {2, "", err} = run(ctx.repo, ["add", "missing.txt"])
    assert err =~ "vf add: git could not stage the paths: exit 128: fatal: pathspec 'missing.txt'"
    assert staged(ctx.repo) == []

    assert_received {:batch, [_trace, %{data: {:command, %{result: :error, exit_code: 2}}}]}
  end

  test "no path is a usage error, with exit 2, and nothing is recorded", ctx do
    assert run(ctx.repo, ["add"]) == {2, "", "vf add: usage: add PATH...\n"}
    refute_received {:batch, _batch}
  end

  test "a backend error that is not a git failure is named by its term", ctx do
    Process.put(:failing, [:add])

    assert act_of(Add, ["add", "x"], ctx.repo, env(), FakeFlowBackend) ==
             {:error, {:failed, "git could not stage the paths: :boom"}}
  end

  test "outside a repository is refused with exit 2", _ctx do
    outside = tmp("outside")

    assert run(outside, ["add", "x"]) == {2, "", "vf add: not in a git repository\n"}
    refute_received {:batch, _batch}
  end
end
