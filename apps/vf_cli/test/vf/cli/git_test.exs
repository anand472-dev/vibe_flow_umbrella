defmodule Vf.CLI.GitTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.Git
  alias Vf.Git.Wrapper

  setup do
    %{repo: repo()}
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  test "vf git runs on the wrapper backend, and its output is the output of the run", ctx do
    assert {0, out, ""} = run_action(Git, ["git", "status"], ctx.repo, env())
    assert out =~ "On branch"
  end

  test "the run records a trace and a command, with the arguments", ctx do
    run_action(Git, ["git", "status"], ctx.repo, env())

    assert_received {:batch,
                     [
                       %{kind: :trace},
                       %{
                         data:
                           {:command,
                            %{result: :pass, exit_code: 0, command: ["vf", "git", "status"]}}
                       }
                     ]}
  end

  test "a git call that exits non-zero exits 2 with git's output, and is recorded as an error",
       ctx do
    assert {2, "", err} =
             run_action(Git, ["git", "rev-parse", "--verify", "no-such-ref"], ctx.repo, env())

    assert err =~ "vf git: git exited with 128: "

    assert_received {:batch,
                     [
                       %{kind: :trace},
                       %{data: {:command, %{result: :error, exit_code: 2}}}
                     ]}
  end

  describe "refusal/1" do
    @refused "vf git: not available yet\n"

    test "push is refused with the not-available-yet wording, whatever follows it" do
      assert Git.refusal(["git", "push"]) == @refused
      assert Git.refusal(["git", "push", "origin", "main"]) == @refused
    end

    test "push is refused behind each global option, with or without its value" do
      for globals <- [
            ["-C", "dir"],
            ["-C", "push"],
            ["-c", "user.name=vf"],
            ["--git-dir", "dir"],
            ["--git-dir=dir"],
            ["--work-tree", "dir"],
            ["--work-tree=dir"],
            ["--namespace", "ns"],
            ["--namespace=ns"],
            ["--config-env", "user.name=VF_NAME"],
            ["--config-env=user.name=VF_NAME"],
            ["--no-pager"],
            ["-P"],
            ["-p"],
            ["--paginate"],
            ["--bare"],
            ["--no-replace-objects"],
            ["--exec-path=dir"],
            ["--exec-path"],
            ["--literal-pathspecs"],
            ["-C", "dir", "-c", "user.name=vf", "--no-pager"],
            ["--git-dir=dir", "--work-tree", "dir"]
          ] do
        assert Git.refusal(["git" | globals] ++ ["push", "origin", "main"]) == @refused,
               inspect(globals)
      end
    end

    test "a value that is consumed is not the subcommand, so status is not refused" do
      for globals <- [["-C", "dir"], ["-c", "push=x"], ["-C", "push"], ["--git-dir=push"]] do
        assert Git.refusal(["git" | globals] ++ ["status"]) == nil, inspect(globals)
      end
    end

    test "a push that is an argument of another subcommand is not refused" do
      assert Git.refusal(["git", "status", "push"]) == nil
      assert Git.refusal(["git", "--no-pager", "log", "push"]) == nil
    end

    test "any other argument list is not refused" do
      assert Git.refusal(["git", "status"]) == nil
      assert Git.refusal(["git", "-C"]) == nil
      assert Git.refusal(["git"]) == nil
      assert Git.refusal(["push", "origin"]) == nil
    end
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
