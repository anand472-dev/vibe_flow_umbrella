defmodule Vf.MainTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  alias Vf.CLI.{Commands, Doctor, Overview, Release, ShellInit}
  alias Vf.Main

  # The commands that are stubs in this build: the ADR-E11 list, less the pipeline commands that are
  # routed (see the entry tests) and the two that are refused by design. `tag` is routed for
  # `--check` and refused otherwise, so it is not a stub.
  # Doctor, help and version are not stubs.

  @refused_commands ~w(push finish)

  @pipeline_commands ~w(init clone start status log delete rename promote worktree completion add unstage commit git debug flush policy tag test rebase update sync integrate publish)

  @built ["doctor", "help", "overview", "release", "shell-init", "version" | @pipeline_commands]
  @commands Enum.sort(@built ++ @refused_commands)

  # Every routed command, by the arguments that name it: the pipeline commands with their subcommands, and
  # the stubs and the refused commands.
  @routed [
            ["doctor"],
            ["help"],
            ["version"],
            ["overview"],
            ["release"],
            ["release", "next"],
            ["shell-init"],
            ["init"],
            ["clone"],
            ["start"],
            ["status"],
            ["add"],
            ["unstage"],
            ["commit"],
            ["log"],
            ["promote"],
            ["delete"],
            ["rename"],
            ["worktree"],
            ["completion"],
            ["git"],
            ["debug"],
            ["debug", "event"],
            ["flush"],
            ["rebase"],
            ["update"],
            ["sync"],
            ["integrate"],
            ["publish"],
            ["policy"],
            ["policy", "list"],
            ["policy", "get"],
            ["policy", "set"],
            ["policy", "add"],
            ["policy", "unset"],
            ["tag"],
            ["test"]
          ] ++ Enum.map(@refused_commands, &[&1])

  # A PATH with no git: doctor stops at its first check, and nothing is probed.
  @env %{"PATH" => ""}

  defp cwd, do: File.cwd!()

  describe "tag" do
    test "anything but none or --check is refused with exit 2, through the entry" do
      for argv <- [["tag", "vf_cli-v0.1.0"], ["tag", "--check", "extra"], ["tag", "-f"]] do
        assert Main.run(argv, cwd(), @env) == {2, "", "vf tag: usage: tag [--check]\n"},
               inspect(argv)
      end
    end
  end

  describe "push and finish" do
    test "are refused with exit 2 and the ADR-E11 wording, through the entry and not the pipeline" do
      for command <- @refused_commands do
        assert Main.run([command], cwd(), @env) ==
                 {2, "", "vf #{command}: not available yet\n"}
      end
    end

    test "the arguments after them do not change the answer" do
      assert Main.run(["push", "origin", "main"], cwd(), @env) ==
               {2, "", "vf push: not available yet\n"}
    end
  end

  describe "policy set, add and unset" do
    test "are routed to the writer, through the entry and not the pipeline: an unknown key is exit 2" do
      for argv <- [
            ["set", "commit.bogus", "5"],
            ["add", "commit.bogus", "5"],
            ["unset", "commit.bogus"]
          ] do
        verb = hd(argv)

        assert Main.run(["policy" | argv], cwd(), @env) ==
                 {2, "", "vf policy #{verb}: unknown key commit.bogus\n"}
      end
    end

    test "a bare policy, or a verb that is not known, is a usage error with exit 2" do
      usage = "vf policy: usage: list | get KEY | set KEY VALUE | add KEY VALUE | unset KEY\n"

      for argv <- [["policy"], ["policy", "frobnicate"]] do
        assert Main.run(argv, cwd(), @env) == {2, "", usage}
      end
    end
  end

  describe "doctor" do
    test "is delegated to Vf.CLI.Doctor.main/3, with the same code and output" do
      for args <- [[], ["--probe"], ["--force"]] do
        assert Main.run(["doctor" | args], cwd(), @env) == Doctor.main(args, cwd(), @env)
      end
    end
  end

  describe "release" do
    setup do
      scratch = Tmp.dir("vf_main_release_")
      File.mkdir_p!(scratch)
      on_exit(fn -> File.rm_rf!(scratch) end)
      repo = Vf.TestRepo.copy(Path.join(scratch, "repo"))
      File.write!(Path.join(repo, "mix.exs"), "defmodule Umbrella.MixProject do\n  use Mix.Project\n\n  def project do\n    [version: \"0.5.0\"]\n  end\nend\n")
      File.write!(Path.join(repo, "CHANGELOG.md"), "# Changelog\n\n## Unreleased\n\n- minor: Add it (feature, PR #1)\n")

      %{repo: repo, env: %{"PATH" => System.get_env("PATH", ""), "XDG_CONFIG_HOME" => scratch}}
    end

    test "next is delegated to Vf.CLI.Release, with the same code and output", %{repo: repo, env: env} do
      assert Main.run(["release", "next"], repo, env) == {0, "bump: minor\nnext: 0.6.0\n", ""}
      assert Main.run(["release", "next"], repo, env) == Release.run(["next"], repo, env)
    end

    test "without a subcommand, or with another one, is a usage error with exit 2" do
      for args <- [[], ["previous"]] do
        assert Main.run(["release" | args], cwd(), @env) == {2, "", "usage: vf release next\n"}
      end
    end
  end

  describe "help" do
    test "prints the usage and one line per command, to stdout, and exits 0" do
      assert {0, out, ""} = Main.run(["help"], cwd(), @env)
      assert out =~ "usage: vf <command> [arguments]\n"

      lines = String.split(out, "\n")

      for command <- @commands do
        assert Enum.any?(lines, &String.starts_with?(&1, "  #{command} ")), command
      end

      names = for "  " <> rest <- lines, do: hd(String.split(rest))
      assert names == Enum.sort(names)
      assert names == @commands
    end

    test "each stub is marked not built yet, and each built command is not" do
      {0, out, ""} = Main.run(["help"], cwd(), @env)
      lines = String.split(out, "\n")

      for command <- @refused_commands do
        assert Enum.any?(
                 lines,
                 &(String.starts_with?(&1, "  #{command} ") and
                     String.ends_with?(&1, "(not available yet)"))
               ),
               command
      end

      for command <- ["doctor", "help", "version" | @pipeline_commands] do
        assert Enum.any?(
                 lines,
                 &(String.starts_with?(&1, "  #{command} ") and
                     not String.ends_with?(&1, "(not built yet)"))
               ),
               command
      end
    end

    test "--help, -h and help with a command give the same help" do
      {0, help_out, ""} = Main.run(["help"], cwd(), @env)

      assert Main.run(["--help"], cwd(), @env) == {0, help_out, ""}
      assert Main.run(["-h"], cwd(), @env) == {0, help_out, ""}
      assert Main.run(["help", "doctor"], cwd(), @env) == {0, help_out, ""}
    end
  end

  describe "overview and shell-init" do
    test "shell-init is delegated to Vf.CLI.ShellInit, with the same code and output" do
      # -h is answered by the entry with the usage of shell-init (see "-h and --help" below).
      for args <- [["bash"], []] do
        assert Main.run(["shell-init" | args], cwd(), @env) == ShellInit.run(args)
      end
    end

    test "overview is delegated to Vf.CLI.Overview, with the same code and output" do
      outside =
        Tmp.dir("vf_main_overview_")

      File.mkdir_p!(outside)

      assert Main.run(["overview"], outside, @env) == Overview.run([], outside, @env)
    end
  end

  describe "version" do
    test "prints vf, the Elixir version and the OTP release, one per line, and exits 0" do
      assert Main.run(["version"], cwd(), @env) ==
               {0,
                "vf #{Mix.Project.config()[:version]}\n" <>
                  "elixir #{System.version()}\n" <>
                  "otp #{:erlang.system_info(:otp_release)}\n", ""}
    end
  end

  describe "command names" do
    test "the help lists the names that Vf.CLI.Commands gives the completion script" do
      {0, out, ""} = Main.run(["help"], cwd(), @env)

      names = for "  " <> rest <- String.split(out, "\n"), do: hd(String.split(rest))

      assert names == Commands.names()
    end
  end

  describe "no arguments" do
    test "prints the help to stderr and exits 2, with nothing on stdout" do
      {0, help_out, ""} = Main.run(["help"], cwd(), @env)
      assert {2, "", ^help_out} = Main.run([], cwd(), @env)
    end
  end

  describe "an unknown command" do
    test "prints its name and the usage to stderr and exits 2" do
      assert Main.run(["frobnicate"], cwd(), @env) ==
               {2, "", "vf: unknown command frobnicate\nusage: vf <command> [arguments]\n"}
    end

    test "is still unknown with -h, since it has no usage of its own" do
      assert {2, "", "vf: unknown command frobnicate\n" <> _usage} =
               Main.run(["frobnicate", "-h"], cwd(), @env)
    end
  end

  describe "-h and --help after a command" do
    # Every routed command, by the arguments that name it. Each one is run with -h and with --help.
    for argv <- @routed, flag <- ~w(-h --help) do
      test "vf #{Enum.join(argv, " ")} #{flag} prints its usage, exits 0, and touches nothing" do
        # A directory that is not a repository, and a state directory that does not exist yet.
        cwd = Tmp.dir("vf_main_help_cwd_")
        File.mkdir_p!(cwd)
        state = Path.join(Tmp.dir("vf_main_help_state_"), "state")
        env = %{"PATH" => "", "VF_STATE_DIR" => state, "HOME" => cwd, "XDG_CONFIG_HOME" => cwd}

        assert {0, out, ""} = Main.run(unquote(argv) ++ [unquote(flag)], cwd, env)
        assert String.starts_with?(out, "usage: vf #{unquote(Enum.join(argv, " "))}")
        assert out =~ "\nExamples:\n"

        refute File.exists?(state)
        assert File.ls!(cwd) == []
      end
    end

    test "the arguments before the flag do not change the usage, and the flag may come last" do
      assert {0, out, ""} = Main.run(["add", "a.txt", "-h"], cwd(), @env)
      assert out == Main.run(["add", "-h"], cwd(), @env) |> elem(1)
      assert out =~ "usage: vf add <path>..."
    end
  end

  describe "the help of each command has one shape" do
    # Every routed command, through the entry: the help is answered for each, with -h.
    test "every command with a usage has a usage line, a paragraph, and two to four examples" do
      for argv <- @routed do
        assert {0, out, ""} = Main.run(argv ++ ["-h"], cwd(), @env), inspect(argv)
        assert [usage, "", paragraph | _rest] = String.split(out, "\n"), inspect(argv)
        assert String.starts_with?(usage, "usage: vf "), inspect(argv)

        assert paragraph != "" and
                 not String.starts_with?(paragraph, ["  ", "Options:", "Examples:"]),
               inspect(argv)

        assert length(examples(out)) in 2..4, inspect(argv)
      end
    end

    test "the examples start with `  $ vf `" do
      for argv <- @routed do
        assert {0, out, ""} = Main.run(argv ++ ["-h"], cwd(), @env), inspect(argv)

        for example <- examples(out) do
          assert String.starts_with?(example, "  $ vf "), inspect({argv, example})
        end
      end
    end
  end

  defp examples(text),
    do: for(line <- String.split(text, "\n"), String.starts_with?(line, "  $ "), do: line)
end
