defmodule Vf.CLI.GitTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.Git
  alias Vf.Git.Wrapper

  @refused "vf git: the cli git backend is not built in this build\n"

  setup do
    %{repo: repo()}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  test "vf git always runs on the cli backend, which refuses in this build, with exit 2", ctx do
    assert run_action(Git, ["git", "status"], ctx.repo, env()) == {2, "", @refused}
  end

  test "the refused run records a trace and a command, with the arguments", ctx do
    run_action(Git, ["git", "status"], ctx.repo, env())

    assert_received {:batch,
                     [
                       %{kind: :trace},
                       %{
                         data:
                           {:command,
                            %{result: :error, exit_code: 2, command: ["vf", "git", "status"]}}
                       }
                     ]}
  end

  test "no argument is a usage error, and nothing is recorded", ctx do
    assert run_action(Git, ["git"], ctx.repo, env()) == {2, "", "vf git: usage: git ARG...\n"}
    refute_received {:batch, _batch}
  end

  test "the arguments run through the backend, and its standard output is the output of the run",
       ctx do
    assert act_of(Git, ["git", "rev-parse", "--abbrev-ref", "HEAD"], ctx.repo, env(), Wrapper) ==
             {:pass, "master\n"}
  end

  test "a git call that exits non-zero is a failure of the run, with git's output", ctx do
    assert {:error, {:failed, message}} =
             act_of(Git, ["git", "not-a-git-command"], ctx.repo, env(), Wrapper)

    assert message =~ "git exited with 1: "
    assert message =~ "not-a-git-command"
  end

  test "a git call that cannot start is a failure of the run", ctx do
    missing = Path.join(ctx.repo, "absent")

    assert {:error, {:failed, "git could not run: " <> _reason}} =
             act_of(Git, ["git", "status"], missing, env(), Wrapper)
  end
end
