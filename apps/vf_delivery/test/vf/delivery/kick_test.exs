defmodule Vf.Delivery.KickTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery
  alias Vf.Delivery.{Lock, State, TestEvents}
  alias Vf.TestRepo.Tmp

  setup do
    scratch = Tmp.dir("vf_delivery_kick_")
    state = Path.join(scratch, "state")
    config = Path.join(scratch, "config")
    bin = Path.join(scratch, "bin")
    marker = Path.join(scratch, "marker")

    File.mkdir_p!(config)
    File.mkdir_p!(bin)
    write_fake_vf(bin, marker)
    write_user_file(config, %{"acme" => %{"sinks" => [%{"name" => "local", "kind" => "otlp"}]}})
    TestEvents.write(state, [TestEvents.debug(1)])

    env = %{"VF_STATE_DIR" => state, "XDG_CONFIG_HOME" => config, "PATH" => bin}
    %{env: env, state: state, marker: marker, config: config}
  end

  # A stand-in `vf` that records its arguments in the marker file.
  defp write_fake_vf(bin, marker) do
    path = Path.join(bin, "vf")
    File.write!(path, "#!/bin/sh\nprintf '%s' \"$*\" > '#{marker}'\n")
    File.chmod!(path, 0o755)
  end

  defp write_user_file(config, document) do
    File.write!(Path.join(config, "vibeflow.json"), JSON.encode!(document))
  end

  # The background child is detached, so the marker appears after the kick has returned.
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

  # A background child that starts would have written the marker within this time.
  defp settle, do: Process.sleep(300)

  test "the kick starts vf flush --background, detached, when events are pending", %{
    env: env,
    marker: marker
  } do
    assert Delivery.flush_kick(env) == :ok
    assert await_marker(marker) == "flush --background"
  end

  test "D-9: with VF_NO_FLUSH=1 no process is started", %{env: env, marker: marker} do
    assert Delivery.flush_kick(Map.put(env, "VF_NO_FLUSH", "1")) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "D-10: while a flush holds the lock, the kick starts no second flush", %{
    env: env,
    state: state,
    marker: marker
  } do
    assert :ok = Lock.acquire(state)

    assert Delivery.flush_kick(env) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "a lock left by a flush that has stopped does not stop the kick", %{
    env: env,
    state: state,
    marker: marker
  } do
    assert :ok = Lock.acquire(state)
    File.touch!(Path.join(state, "flush.lock"), System.os_time(:second) - 600)

    assert Delivery.flush_kick(env) == :ok
    assert await_marker(marker) == "flush --background"
  end

  test "nothing is started when every declared sink is caught up", %{
    env: env,
    state: state,
    marker: marker
  } do
    :ok = State.write(state, %State{key: "acme.local", cursor: 1})

    assert Delivery.flush_kick(env) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "a sink whose breaker is open is not due, so no flush is started for it", %{
    env: env,
    state: state,
    marker: marker
  } do
    breaker_until = System.system_time(:second) + 100
    :ok = State.write(state, %State{key: "acme.local", breaker_until: breaker_until, failures: 5})

    assert Delivery.flush_kick(env) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "nothing is started when no sink is declared", %{env: env, config: config, marker: marker} do
    write_user_file(config, %{})

    assert Delivery.flush_kick(env) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "nothing is started when there is no spool to read", %{env: env, marker: marker} do
    empty = Tmp.dir("vf_delivery_kick_empty_")

    assert Delivery.flush_kick(%{env | "VF_STATE_DIR" => empty}) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "nothing is started when the spool cannot be read", %{
    env: env,
    state: state,
    marker: marker
  } do
    segment = Path.join([state, "spool", "segments", "events.ndjson"])
    File.rm!(segment)
    File.mkdir_p!(segment)

    assert Delivery.flush_kick(env) == :ok
    settle()
    refute File.exists?(marker)
  end

  test "nothing is started when no vf is on the PATH, and the kick still returns", %{env: env} do
    assert Delivery.flush_kick(%{env | "PATH" => ""}) == :ok
  end

  test "without a state directory the kick returns without reading anything", %{env: env} do
    assert Delivery.flush_kick(Map.delete(env, "VF_STATE_DIR")) == :ok
  end
end
