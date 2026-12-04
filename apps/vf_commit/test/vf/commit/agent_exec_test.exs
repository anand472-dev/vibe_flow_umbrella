defmodule Vf.Commit.Agent.ExecTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.{CommandSpec, Exec, RawOutput}
  alias Vf.TestRepo.Tmp

  @exec %Exec{}

  defp spec(argv, opts \\ []) do
    %CommandSpec{
      argv: argv,
      stdin: Keyword.get(opts, :stdin),
      output_file: Keyword.get(opts, :output_file),
      timeout: Keyword.get(opts, :timeout, 5_000)
    }
  end

  # EX-2 (I1): an argv with shell metacharacters is one argument, and nothing else runs.
  test "EX-2: argv with shell metacharacters is passed as one argument, with no shell" do
    assert {:ok, %RawOutput{stdout: "a;b\n", exit: 0}} =
             Exec.run(@exec, spec(["/bin/echo", "a;b"]), false)
  end

  # EX-3 (I2): a variable the parent has, and the allowlist does not name, does not reach the child.
  test "EX-3: a parent variable that is not in env_allow does not reach the child" do
    System.put_env("VF_COMMIT_EX3_SECRET", "x")
    on_exit(fn -> System.delete_env("VF_COMMIT_EX3_SECRET") end)

    assert {:ok, %RawOutput{stdout: out}} = Exec.run(@exec, spec(["/usr/bin/env"]), false)
    refute out =~ "VF_COMMIT_EX3_SECRET"
  end

  # EX-4 (I2): a variable that env_allow names reaches the child.
  test "EX-4: a parent variable named in env_allow reaches the child" do
    System.put_env("VF_COMMIT_EX4_FOO", "bar")
    on_exit(fn -> System.delete_env("VF_COMMIT_EX4_FOO") end)

    exec = %Exec{env_allow: ["VF_COMMIT_EX4_FOO", "VF_COMMIT_EX4_UNSET"]}
    assert {:ok, %RawOutput{stdout: out}} = Exec.run(exec, spec(["/usr/bin/env"]), false)
    assert out =~ "VF_COMMIT_EX4_FOO=bar"
    refute out =~ "VF_COMMIT_EX4_UNSET"
  end

  # EX-6 (I4): a child that runs past the timeout is an error, and the child is gone afterwards.
  test "EX-6: a child past its timeout is killed, and the error names the timeout" do
    assert Exec.run(@exec, spec(["/bin/sleep", "123.4567"], timeout: 200), false) ==
             {:error, {:timeout, 200}}

    assert gone?("sleep 123.4567")
  end

  # EX-7: a program that does not exist is not found, and its name is returned.
  test "EX-7: a binary that does not exist is {:not_found, name}" do
    assert Exec.run(@exec, spec(["/nonexistent/agent"]), false) ==
             {:error, {:not_found, "/nonexistent/agent"}}
  end

  test "a program named without a path is looked up on the PATH" do
    assert {:ok, %RawOutput{stdout: "vf-commit\n"}} =
             Exec.run(@exec, spec(["echo", "vf-commit"]), false)
  end

  test "an argv with no program is not found" do
    assert Exec.run(@exec, spec([]), false) == {:error, {:not_found, ""}}
  end

  # EX-8: a child that exits 3 is an output with exit 3, not an error.
  test "EX-8: a child that exits with 3 returns its output with exit 3" do
    assert {:ok, %RawOutput{stdout: "hi", stderr: "", exit: 3, output_file: nil}} =
             Exec.run(@exec, spec(["/bin/sh", "-c", "printf hi; exit 3"]), false)
  end

  # EX-9: a pseudo-terminal is refused in this build (ADR-E11).
  test "EX-9: an agent that needs a pseudo-terminal is refused, and nothing runs" do
    assert {:error, {:io, message}} = Exec.run(@exec, spec(["/bin/echo", "x"]), true)
    assert message =~ "pseudo-terminal"
  end

  # EX-10: an output file is refused in this build, so the parse never reads one.
  test "EX-10: a command with an output file is refused in this build" do
    assert {:error, {:io, message}} =
             Exec.run(@exec, spec(["/bin/echo", "x"], output_file: "out.json"), false)

    assert message =~ "output file"
  end

  # EX-1 and EX-5 are not built: Vf.Exec refuses stdin. The stdin of a spec is refused, and so is
  # an input that the program cannot read.
  test "stdin is refused in this build, because Vf.Exec refuses input" do
    assert {:error, {:io, message}} = Exec.run(@exec, spec(["/bin/cat"], stdin: "hi"), false)
    assert message =~ "stdin"
  end

  # A working directory that is not there is a spawn error from Vf.Exec, which is an io error here.
  test "a working directory that does not exist is an io error, and nothing runs" do
    assert {:error, {:io, message}} =
             Exec.run(%Exec{cd: "/nonexistent/vf-dir"}, spec(["/bin/echo", "x"]), false)

    assert message =~ "/nonexistent/vf-dir"
  end

  test "the child runs in the working directory the exec is given" do
    dir = Tmp.dir("vf_commit_exec_cd_")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:ok, %RawOutput{stdout: out, exit: 0}} =
             Exec.run(%Exec{cd: dir}, spec(["/bin/pwd"]), false)

    assert String.trim(out) |> String.ends_with?(Path.basename(dir))
  end

  # EX-11: version/2 runs `<binary> --version` and returns its text.
  test "EX-11: version/2 returns the output of --version" do
    script = version_script("echo '2.1.332 (Claude Code)'")
    assert Exec.version(script, 5_000) == {:ok, "2.1.332 (Claude Code)"}
  end

  test "version/2: a program that is not there is not found" do
    assert Exec.version("/nonexistent/claude", 5_000) ==
             {:error, {:not_found, "/nonexistent/claude"}}
  end

  test "version/2: a non-zero exit is an exit error, with the output" do
    script = version_script("echo 'no version'; exit 4")
    assert Exec.version(script, 5_000) == {:error, {:exit, 4, "no version\n"}}
  end

  test "version/2: a probe that runs past the timeout is a timeout error" do
    script = version_script("exec sleep 5")
    assert Exec.version(script, 100) == {:error, {:timeout, 100}}
  end

  # Whether no process with this command line is left. A killed child may take a moment to be reaped.
  defp gone?(pattern, tries \\ 40) do
    case System.cmd("pgrep", ["-f", pattern], stderr_to_stdout: true) do
      {_out, 1} ->
        true

      _running when tries > 0 ->
        Process.sleep(50)
        gone?(pattern, tries - 1)

      _running ->
        false
    end
  end

  # EX-12 (I1): no source in lib/ runs a shell, with `sh -c` or `System.cmd("sh", ...)`.
  test "EX-12: no source in lib/ runs a shell" do
    offenders =
      "lib/**/*.ex"
      |> Path.wildcard()
      |> Enum.filter(&(File.read!(&1) =~ ~r/sh -c|System\.cmd\(\s*"sh"/))

    assert offenders == []
  end

  # NFR-E4: the agent runner starts its process through Vf.Exec, and no other source in this app starts one.
  test "NFR-E4: no source in lib/ starts a process except through Vf.Exec" do
    offenders =
      "lib/**/*.ex"
      |> Path.wildcard()
      |> Enum.filter(&(File.read!(&1) =~ ~r/System\.cmd\(|Port\.open\(/))

    assert offenders == []
  end

  defp version_script(body) do
    dir = Tmp.dir("vf_commit_version_")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "claude")
    File.write!(path, "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then\n#{body}\nfi\n")
    File.chmod!(path, 0o755)
    path
  end
end
