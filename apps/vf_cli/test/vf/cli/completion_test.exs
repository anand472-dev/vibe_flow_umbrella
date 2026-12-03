defmodule Vf.CLI.CompletionTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.{Commands, Completion}

  @shells ~w(bash zsh fish)

  # A test that runs a shell is skipped when that shell is not installed. ExUnit does not print
  # a skip reason, so the module prints one line for each missing shell when it loads.
  @skip %{
    "bash" => if(System.find_executable("bash"), do: false, else: "bash is not installed"),
    "zsh" => if(System.find_executable("zsh"), do: false, else: "zsh is not installed"),
    "fish" => if(System.find_executable("fish"), do: false, else: "fish is not installed")
  }

  for {_shell, reason} <- @skip, is_binary(reason) do
    IO.puts(reason <> ": its completion tests are skipped")
  end

  defp run(argv), do: run_action(Completion, argv, tmp("outside"), %{"HOME" => tmp("home")})

  defp script!(shell) do
    assert {0, script, ""} = run(["completion", shell])
    script
  end

  defp write_script(shell, script) do
    path = Path.join(tmp("completion-#{shell}"), "vf")
    File.write!(path, script)
    path
  end

  test "each shell prints a script that names every subcommand, and records nothing" do
    for shell <- @shells do
      script = script!(shell)

      for command <- Commands.names() do
        assert script =~ command, "#{shell} does not name #{command}"
      end
    end

    # The action needs no repository, so the run writes no batch to the spool.
    refute_received {:batch, _batch}
  end

  test "the names are the subcommands, sorted and without repeats" do
    names = Commands.names()

    assert names == Enum.sort(Enum.uniq(names))
    assert "completion" in names and "shell-init" in names and "worktree" in names
  end

  for {shell, args} <- [{"bash", []}, {"zsh", ["-f"]}, {"fish", ["--no-config"]}] do
    @tag skip: @skip[shell]
    test "the #{shell} script parses in #{shell}" do
      path = write_script(unquote(shell), script!(unquote(shell)))

      assert {_out, 0} =
               System.cmd(unquote(shell), unquote(args) ++ ["-n", path], stderr_to_stdout: true)
    end
  end

  @tag skip: @skip["bash"]
  test "the bash script completes the subcommand names in the first argument" do
    path = write_script("bash", script!("bash"))

    {out, 0} =
      System.cmd(
        "bash",
        [
          "-c",
          ~s|source "#{path}"; COMP_WORDS=(vf ov); COMP_CWORD=1; _vf_complete; echo "${COMPREPLY[*]}"|
        ],
        stderr_to_stdout: true
      )

    assert String.trim(out) == "overview"

    {out, 0} =
      System.cmd(
        "bash",
        [
          "-c",
          ~s|source "#{path}"; COMP_WORDS=(vf doctor ov); COMP_CWORD=2; _vf_complete; echo "[${COMPREPLY[*]}]"|
        ],
        stderr_to_stdout: true
      )

    assert String.trim(out) == "[]"
  end

  @tag skip: @skip["zsh"]
  test "the zsh script registers vf with compdef when compdef is defined, and does nothing otherwise" do
    path = write_script("zsh", script!("zsh"))

    {out, 0} =
      System.cmd("zsh", ["-f", "-c", ~s|compdef() { print -r -- "$@" }; source "#{path}"|],
        stderr_to_stdout: true
      )

    assert out == "_vf vf\n"

    assert {"", 0} = System.cmd("zsh", ["-f", "-c", ~s|source "#{path}"|], stderr_to_stdout: true)
  end

  @tag skip: @skip["fish"]
  test "the fish script completes the subcommand names where none is typed yet" do
    path = write_script("fish", script!("fish"))

    {out, 0} =
      System.cmd("fish", ["--no-config", "-c", ~s|source "#{path}"; complete -C 'vf ver'|],
        stderr_to_stdout: true
      )

    assert String.trim(out) == "version"
  end

  test "no shell, an unknown shell and more than one argument are usage errors, with exit 2" do
    assert run(["completion"]) ==
             {2, "", "vf completion: a shell is required: bash, zsh or fish\n"}

    assert run(["completion", "tcsh"]) ==
             {2, "", "vf completion: unknown shell tcsh: use bash, zsh or fish\n"}

    assert run(["completion", "bash", "zsh"]) ==
             {2, "", "vf completion: one shell is expected: bash, zsh or fish\n"}
  end
end
