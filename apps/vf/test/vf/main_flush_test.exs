defmodule Vf.MainFlushTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Delivery.{Lock, State}
  alias Vf.Main
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  @usage "usage: vf flush [--background] [--retry-now]\n"

  setup do
    scratch = Tmp.dir("vf_main_flush_")
    state = Path.join(scratch, "state")
    config = Path.join(scratch, "config")
    File.mkdir_p!(config)
    declare(config, [%{"name" => "local", "kind" => "otlp"}])

    env = %{"VF_STATE_DIR" => state, "XDG_CONFIG_HOME" => config, "VF_NO_FLUSH" => "1"}

    %{
      scratch: scratch,
      state: state,
      config: config,
      env: env,
      repo: TestRepo.copy(Path.join(scratch, "repo"))
    }
  end

  defp declare(config, sinks) do
    document = %{"acme" => %{"sinks" => sinks}}
    File.write!(Path.join(config, "vibeflow.json"), JSON.encode!(document))
  end

  # Runs `vf` and returns its code, and what it wrote on standard output and standard error.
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

  defp record_debug(repo, env, n) do
    vf(["debug", "event", "--data", ~s({"n": #{n}})], repo, env)
  end

  # The background child is detached, so its marker appears after `vf` has returned.
  defp await_marker(marker, attempts \\ 250) do
    cond do
      File.exists?(marker) ->
        File.read!(marker)

      attempts == 0 ->
        flunk("the background flush did not start")

      true ->
        Process.sleep(20)
        await_marker(marker, attempts - 1)
    end
  end

  test "vf flush delivers what the runs recorded, and a second flush sends only what is new", %{
    repo: repo,
    env: env,
    state: state
  } do
    assert %{code: 0, err: ""} = record_debug(repo, env, 1)

    # The debug run spools its trace, its debug event and its command event: three events.
    assert %{code: 0, out: "flush: delivered 3, failed 0\n", err: ""} = vf(["flush"], repo, env)

    otlp = Path.join([state, "sinks", "acme.local.otlp.ndjson"])
    assert length(String.split(File.read!(otlp), "\n", trim: true)) == 1
    assert %State{cursor: 3} = State.read(state, "acme.local")

    assert %{code: 0, out: "flush: delivered 0, failed 0\n"} = vf(["flush"], repo, env)

    assert %{code: 0} = record_debug(repo, env, 2)
    assert %{code: 0, out: "flush: delivered 3, failed 0\n"} = vf(["flush"], repo, env)
    assert length(String.split(File.read!(otlp), "\n", trim: true)) == 2
  end

  test "vf flush -h prints its usage, exits 0, and touches nothing", %{
    scratch: scratch,
    state: state,
    env: env
  } do
    cwd = Path.join(scratch, "elsewhere")
    File.mkdir_p!(cwd)

    assert {0, out, ""} = Main.run(["flush", "-h"], cwd, env)
    assert String.starts_with?(out, @usage <> "\n")
    assert out =~ "\nOptions:\n  --background  run as the background kick does"
    assert out =~ "  --retry-now   clear the skipped sinks before the pass\n"
    assert {0, ^out, ""} = Main.run(["flush", "--help"], cwd, env)
    refute File.exists?(state)
  end

  test "an argument that flush does not know is a usage error, and nothing is delivered", %{
    repo: repo,
    env: env
  } do
    assert %{code: 2, out: "", err: err} = vf(["flush", "--sink", "acme.local"], repo, env)
    assert err == "vf flush: usage: flush [--background] [--retry-now]\n"
  end

  test "with no sink declared, flush says so and exits 0", %{repo: repo, env: env, config: config} do
    declare(config, [])

    assert %{code: 0, out: "no delivery sinks are configured\n", err: ""} =
             vf(["flush"], repo, env)
  end

  test "a background flush while another holds the lock does nothing, and exits 0", %{
    repo: repo,
    env: env,
    state: state
  } do
    assert %{code: 0} = record_debug(repo, env, 1)
    assert :ok = Lock.acquire(state)

    assert %{code: 0, out: "", err: ""} = vf(["flush", "--background"], repo, env)
    assert Lock.held?(state)
    assert %State{cursor: 0} = State.read(state, "acme.local")
  end

  test "a recorded run kicks a background flush, which starts detached, when events are due", %{
    scratch: scratch,
    repo: repo,
    env: env
  } do
    bin = Path.join(scratch, "bin")
    marker = Path.join(scratch, "marker")
    File.mkdir_p!(bin)
    File.write!(Path.join(bin, "vf"), "#!/bin/sh\nprintf '%s' \"$*\" > '#{marker}'\n")
    File.chmod!(Path.join(bin, "vf"), 0o755)

    kicking =
      env
      |> Map.delete("VF_NO_FLUSH")
      |> Map.put("PATH", bin <> ":" <> System.get_env("PATH", ""))

    assert %{code: 0} = record_debug(repo, kicking, 1)
    assert await_marker(marker) == "flush --background"
  end

  test "a recorded run with no vf on the PATH is not failed by the kick", %{repo: repo, env: env} do
    kicking = env |> Map.delete("VF_NO_FLUSH") |> Map.put("PATH", "")

    assert %{code: 0, err: ""} = record_debug(repo, kicking, 1)
  end
end
