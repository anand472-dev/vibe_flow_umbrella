defmodule Vf.MainQualityTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Main
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  # A repository of its own, a directory for the `just` binary, and a state directory that must stay
  # absent, because `vf test` is read-only and records nothing.
  setup do
    scratch = Tmp.dir("vf_main_quality_")
    File.mkdir_p!(scratch)
    repo = TestRepo.copy(Path.join(scratch, "repo"))
    bin = Path.join(scratch, "bin")
    state = Path.join(scratch, "state")

    env = %{
      "PATH" => bin <> ":" <> System.get_env("PATH", ""),
      "VF_STATE_DIR" => state,
      "XDG_CONFIG_HOME" => scratch
    }

    %{repo: repo, bin: bin, state: state, env: env, scratch: scratch}
  end

  # A `just` that lists the recipes vf-check and vf-test, and runs each with the exit code given.
  defp fake_just(bin, test_exit) do
    File.mkdir_p!(bin)
    path = Path.join(bin, "just")

    File.write!(path, """
    #!/bin/sh
    if [ "$1" = "--dump" ]; then
      printf '%s' '{"recipes":{"vf-check":{},"vf-test":{}}}'
      exit 0
    fi
    case "$1" in
      vf-check) echo "checking"; exit 0 ;;
      vf-test) echo "testing"; exit #{test_exit} ;;
    esac
    """)

    File.chmod!(path, 0o755)
  end

  defp justfile(repo), do: File.write!(Path.join(repo, "justfile"), "vf-check:\n    true\n")

  defp vf(argv, cwd, env) do
    test = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(test, {:code, Main.run(argv, cwd, env)}) end)
        send(test, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    %{code: code, out: stdout, err: stderr}
  end

  describe "vf test" do
    test "runs the check and the test recipe, prints each step, exits 0, and records nothing", %{
      repo: repo,
      bin: bin,
      state: state,
      env: env
    } do
      justfile(repo)
      fake_just(bin, 0)

      assert %{code: 0, out: out, err: ""} = vf(["test"], repo, env)
      assert out == "checking\nPASS check: vf-check\ntesting\nPASS test: vf-test\n"
      refute File.exists?(state)
    end

    test "TR-4: a failing test recipe prints its output and its FAIL line on stdout, and exits 1", %{
      repo: repo,
      bin: bin,
      state: state,
      env: env
    } do
      justfile(repo)
      fake_just(bin, 1)

      assert %{code: 1, out: out, err: ""} = vf(["test"], repo, env)
      assert out == "checking\nPASS check: vf-check\ntesting\nFAIL test: vf-test exited 1\n"
      refute File.exists?(state)
    end

    test "a repository with no justfile is a usage error, exit 2, and nothing runs", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0)

      assert %{code: 2, out: "", err: "vf test: no justfile in the repository\n"} =
               vf(["test"], repo, env)
    end

    test "a just that is not on the PATH exits 127", %{repo: repo, scratch: scratch} do
      justfile(repo)
      # The PATH keeps git and drops every directory that has a just, so no just is found.
      path =
        "PATH"
        |> System.get_env("")
        |> String.split(":")
        |> Enum.reject(&File.exists?(Path.join(&1, "just")))
        |> Enum.join(":")

      env = %{"PATH" => path, "XDG_CONFIG_HOME" => scratch}

      assert %{code: 127, out: "", err: "vf test: just is not on PATH; install just\n"} =
               vf(["test"], repo, env)
    end

    test "an argument after test is a usage error, exit 2", %{repo: repo, bin: bin, env: env} do
      justfile(repo)
      fake_just(bin, 0)

      assert %{code: 2, out: "", err: "vf test: usage: vf test\n"} =
               vf(["test", "--check"], repo, env)
    end
  end
end
