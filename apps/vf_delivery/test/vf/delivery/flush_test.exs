defmodule Vf.Delivery.FlushTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery.{Flush, Lock, State, TestEvents}
  alias Vf.Pipeline.Cx
  alias Vf.TestRepo.Tmp

  setup do
    scratch = Tmp.dir("vf_delivery_flush_")
    state = Path.join(scratch, "state")
    config = Path.join(scratch, "config")
    File.mkdir_p!(config)

    %{
      state: state,
      config: config,
      env: %{"VF_STATE_DIR" => state, "XDG_CONFIG_HOME" => config}
    }
  end

  defp declare(config, sinks) do
    document = %{"acme" => %{"sinks" => sinks}}
    File.write!(Path.join(config, "vibeflow.json"), JSON.encode!(document))
  end

  defp run(env, args) do
    cx = %Cx{argv: ["flush" | args], env: env, cwd: env["VF_STATE_DIR"]}

    case Flush.act(cx) do
      {:ok, :pass, cx} -> {:ok, IO.iodata_to_binary(cx.output)}
      other -> other
    end
  end

  @otlp [%{"name" => "local", "kind" => "otlp"}]

  test "the action has the name flush, no repository, and no mutation, so it records nothing" do
    assert Flush.name() == "flush"
    assert Flush.needs() == :repo_optional
    assert Flush.mutation() == nil
    assert Flush.preflight(:cx) == {:ok, :cx}
  end

  test "an argument it does not know is a usage error", %{env: env} do
    assert run(env, ["--sink", "acme.local"]) ==
             {:error, {:usage, "usage: flush [--background] [--retry-now]"}}
  end

  test "without a state variable the flush is unavailable" do
    assert {:error, {:unavailable, message}} = run(%{}, [])
    assert message == "no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME"
  end

  test "with no sink declared it says so, and reads nothing", %{env: env} do
    assert run(env, []) == {:ok, "no delivery sinks are configured\n"}
  end

  test "a user file that does not read is an error, and the message names the sinks", %{
    env: env,
    config: config
  } do
    File.write!(Path.join(config, "vibeflow.json"), "not json")

    assert {:error, {:unavailable, "sinks: " <> _reason}} = run(env, [])
  end

  test "with a declared sink and no spool, the summary reads zero", %{env: env, config: config} do
    declare(config, @otlp)

    assert run(env, []) == {:ok, "flush: delivered 0, failed 0\n"}
  end

  test "a flush delivers the spooled events, and prints how many it settled", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1), TestEvents.debug(2)])

    assert run(env, []) == {:ok, "flush: delivered 2, failed 0\n"}
    assert %State{cursor: 2} = State.read(state, "acme.local")
  end

  test "--retry-now clears the breaker of a sink before it tries it", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1)])
    open_until = System.system_time(:second) + 100
    :ok = State.write(state, %State{key: "acme.local", breaker_until: open_until, failures: 5})

    assert run(env, []) == {:ok, "flush: delivered 0, failed 0\n"}
    assert %State{breaker_until: ^open_until} = State.read(state, "acme.local")

    assert run(env, ["--retry-now"]) == {:ok, "flush: delivered 1, failed 0\n"}
    assert %State{breaker_until: nil, failures: 0, cursor: 1} = State.read(state, "acme.local")
  end

  test "a sink that refuses its batch makes the summary say stopped", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.trace(1)])

    # A file that cannot be written: the otlp file sits under <state>/sinks, so a file there refuses it.
    File.mkdir_p!(state)
    File.write!(Path.join(state, "sinks"), "not a directory")

    assert run(env, []) == {:ok, "flush: delivered 0, failed 1, stopped\n"}
    assert %State{cursor: 0, failures: 1} = State.read(state, "acme.local")
  end

  test "a spool whose schema header is corrupt is an error, and nothing is delivered", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1)])
    File.write!(Path.join([state, "spool", "schema"]), "not a version")

    assert {:error, {:unavailable, "cannot flush: {:spool, {:unwritable, " <> _rest}} =
             run(env, [])
  end

  test "a spool that cannot be read is an error", %{env: env, config: config, state: state} do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1)])
    segment = Path.join([state, "spool", "segments", "events.ndjson"])
    File.rm!(segment)
    File.mkdir_p!(segment)

    assert {:error, {:unavailable, "cannot flush: " <> _reason}} = run(env, [])
  end

  test "--background takes the flush lock, delivers, and releases the lock", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1)])

    assert run(env, ["--background"]) == {:ok, "flush: delivered 1, failed 0\n"}
    refute Lock.held?(state)
  end

  test "--background while a flush holds the lock does nothing, and leaves the lock alone", %{
    env: env,
    config: config,
    state: state
  } do
    declare(config, @otlp)
    TestEvents.write(state, [TestEvents.debug(1)])
    assert :ok = Lock.acquire(state)

    assert run(env, ["--background"]) == {:ok, ""}
    assert Lock.held?(state)
    assert %State{cursor: 0} = State.read(state, "acme.local")
  end

  test "--background with a lock that cannot be made is unavailable", %{env: env, state: state} do
    File.mkdir_p!(Path.dirname(state))
    File.write!(state, "not a directory")

    assert {:error, {:unavailable, "cannot take the flush lock: " <> _reason}} =
             run(env, ["--background"])
  end
end
