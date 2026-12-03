defmodule Vf.CLI.ShellInitTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.ShellInit

  @shells ~w(bash zsh fish)

  test "each shell gets a script that defines vf and passes the VF_CD file" do
    for shell <- @shells do
      assert {0, script, ""} = ShellInit.run([shell])
      assert script =~ ~r/^(vf\(\) \{|function vf)$/m
      assert script =~ "VF_CD"
    end
  end

  test "-h and --help print the usage, to stdout, and exit 0" do
    for flag <- ["-h", "--help"] do
      assert {0, help, ""} = ShellInit.run([flag])
      assert help =~ "usage: vf shell-init <bash|zsh|fish>"
    end
  end

  test "no shell, an unknown shell and more than one argument are usage errors" do
    assert {2, "", error} = ShellInit.run([])
    assert error =~ "a shell is required"

    assert {2, "", error} = ShellInit.run(["tcsh"])
    assert error == "vf shell-init: unknown shell tcsh; use bash, zsh or fish\n"

    assert {2, "", error} = ShellInit.run(["bash", "zsh"])
    assert error =~ "one shell is expected"
  end

  test "each script parses in its own shell" do
    for {shell, args} <- [{"bash", []}, {"zsh", ["-f"]}, {"fish", ["--no-config"]}] do
      {:ok, script} = ShellInit.run([shell]) |> then(fn {0, out, ""} -> {:ok, out} end)
      path = Path.join(tmp("parse-#{shell}"), "vf")
      File.write!(path, script)

      assert {_out, 0} = System.cmd(shell, args ++ ["-n", path], stderr_to_stdout: true)
    end
  end

  describe "the function, run in its shell" do
    setup do
      bin = tmp("bin")
      File.mkdir_p!(bin)
      fake = Path.join(bin, "vf")

      # The fake writes its second argument, the worktree, into the VF_CD file.
      File.write!(fake, ~S"""
      #!/bin/sh
      printf '%s' "$2" > "$VF_CD"
      """)

      File.chmod!(fake, 0o755)

      scripts =
        for shell <- @shells, into: %{} do
          {:ok, script} = ShellInit.run([shell]) |> then(fn {0, out, ""} -> {:ok, out} end)
          path = Path.join(tmp("script-#{shell}"), "vf")
          File.write!(path, script)
          {shell, path}
        end

      %{path: "#{bin}:#{System.get_env("PATH")}", scripts: scripts}
    end

    test "moves the shell into the worktree that the command reports", %{path: path, scripts: scripts} do
      target = tmp("worktree")
      File.mkdir_p!(target)
      expected = pwd(target)

      for shell <- @shells do
        assert {out, 0} = run_in(shell, scripts[shell], ["start", target], path)
        assert String.trim(out) == expected, shell
      end
    end

    test "stays where it is when the command reports no path", %{path: path, scripts: scripts} do
      here = tmp("here")
      File.mkdir_p!(here)
      expected = pwd(here)

      for shell <- @shells do
        assert {out, 0} = run_in(shell, scripts[shell], ["status"], path, here)
        assert String.trim(out) == expected, shell
      end
    end

    test "a path that does not exist fails the call with status 1", %{path: path, scripts: scripts} do
      missing = Path.join(tmp("parent"), "missing")

      for shell <- @shells do
        assert {_out, 1} = run_in(shell, scripts[shell], ["start", missing], path), shell
      end
    end
  end

  # Runs `vf <args>` in `shell`, after the script, in directory `cwd`, and prints the directory.
  defp run_in(shell, script, args, path, cwd \\ nil) do
    command = Enum.join(["vf" | args], " ")
    env = [{"PATH", path}]
    opts = [env: env, stderr_to_stdout: true] ++ if(cwd, do: [cd: cwd], else: [])

    case shell do
      "fish" -> System.cmd("fish", ["--no-config", "-c", "source #{script}; #{command}; set code $status; pwd -P; exit $code"], opts)
      "zsh" -> System.cmd("zsh", ["-f", "-c", ". #{script}; #{command}; c=$?; pwd -P; exit $c"], opts)
      "bash" -> System.cmd("bash", ["-c", ". #{script}; #{command}; c=$?; pwd -P; exit $c"], opts)
    end
  end

  defp pwd(dir) do
    {out, 0} = System.cmd("pwd", ["-P"], cd: dir)
    String.trim(out)
  end
end
