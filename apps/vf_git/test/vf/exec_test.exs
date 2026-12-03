defmodule Vf.ExecTest do
  use ExUnit.Case, async: false

  alias Vf.Exec

  @sh "/bin/sh"

  test "returns the output and the exit code of a process" do
    assert Exec.run(@sh, ["-c", "printf hi; exit 3"]) == {:ok, {"hi", 3}}
  end

  test "a successful process returns exit code 0" do
    assert Exec.run(@sh, ["-c", "printf done"]) == {:ok, {"done", 0}}
  end

  test "collects output that arrives in several chunks" do
    {:ok, {out, 0}} = Exec.run(@sh, ["-c", "i=0; while [ $i -lt 2000 ]; do printf abcdefghij; i=$((i+1)); done"])

    assert byte_size(out) == 20_000
  end

  test ":cd sets the working directory" do
    dir = Path.join(System.tmp_dir!(), "vf_exec_cd_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:ok, {out, 0}} = Exec.run(@sh, ["-c", "pwd -P"], cd: dir)
    assert String.trim(out) == canonical(dir)
  end

  test "a :cd that is not a directory is an error, and nothing is spawned" do
    missing = Path.join(System.tmp_dir!(), "vf_exec_missing_#{System.unique_integer([:positive])}")
    file = Path.join(System.tmp_dir!(), "vf_exec_file_#{System.unique_integer([:positive])}")
    File.write!(file, "")
    on_exit(fn -> File.rm(file) end)

    assert {:error, {:spawn, message}} = Exec.run(@sh, ["-c", "pwd -P"], cd: missing)
    assert message =~ missing
    assert {:error, {:spawn, _message}} = Exec.run(@sh, ["-c", "pwd -P"], cd: file)
  end

  test ":env passes variables to the process" do
    assert {:ok, {out, 0}} = Exec.run(@sh, ["-c", "printf %s \"$VF_TEST_X\""], env: [{"VF_TEST_X", "value"}])

    assert out == "value"
  end

  test "an inherited variable that is not allowed does not reach the process" do
    System.put_env("VF_EXEC_LEAK", "secret")
    on_exit(fn -> System.delete_env("VF_EXEC_LEAK") end)

    assert {:ok, {out, 0}} = Exec.run(@sh, ["-c", "printf %s \"${VF_EXEC_LEAK:-unset}\""])

    assert out == "unset"
  end

  test "an allowed variable reaches the process" do
    assert {:ok, {out, 0}} = Exec.run(@sh, ["-c", "printf %s \"$HOME\""])

    assert out == System.get_env("HOME")
  end

  test "a caller's :env wins over an allowed variable of the same name" do
    assert {:ok, {out, 0}} = Exec.run(@sh, ["-c", "printf %s \"$HOME\""], env: [{"HOME", "/custom"}])

    assert out == "/custom"
  end

  test "a process that runs past the timeout is killed" do
    started = System.monotonic_time(:millisecond)

    assert Exec.run("/bin/sleep", ["30"], timeout: 200) == {:error, :timeout}
    assert System.monotonic_time(:millisecond) - started < 5_000
  end

  test ":input is refused, because a port cannot feed stdin alone" do
    assert Exec.run(@sh, ["-c", "cat"], input: "x") == {:error, :stdin_unsupported}
  end

  test "a binary that cannot be started is an error, not a raise" do
    assert {:error, {:spawn, message}} = Exec.run("/nonexistent/vf-binary", [])
    assert is_binary(message)
  end

  test "an environment value that is not text is an error, not a raise" do
    assert {:error, {:spawn, _message}} = Exec.run(@sh, ["-c", "true"], env: [{"VF_BAD", 1}])
  end

  defp canonical(path) do
    {out, 0} = System.cmd(@sh, ["-c", "pwd -P"], cd: path)
    String.trim(out)
  end
end
