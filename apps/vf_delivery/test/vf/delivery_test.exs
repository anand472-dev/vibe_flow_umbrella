defmodule Vf.DeliveryTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery
  alias Vf.Delivery.{FakeSink, FlushReport, OTLPFile, Pass, State, TestEvents, TransporterFile}
  alias Vf.Spool.PathEnv
  alias Vf.TestRepo.Tmp

  import TestEvents, only: [debug: 1, ids: 1, spool: 1, write: 2]

  setup do
    %{state: Tmp.dir("vf_delivery_state_")}
  end

  defp fake(respond \\ &FakeSink.accept/1), do: {FakeSink, %FakeSink{respond: respond}}

  defp flush(state, sinks, due \\ :now, mode \\ :normal) do
    Delivery.flush(spool(state), sinks, due, mode)
  end

  defp read_state(state), do: State.read(state, "acme.fake")

  describe "opening a sink" do
    test "an otlp or a transporter declaration opens a file sink under the state directory", %{
      state: state
    } do
      assert {:ok, {OTLPFile, %OTLPFile{key: "acme.local", path: otlp}}} =
               Delivery.open(%{key: "acme.local", kind: "otlp"}, state)

      assert otlp == Path.join([state, "sinks", "acme.local.otlp.ndjson"])

      assert {:ok, {TransporterFile, %TransporterFile{key: "acme.waka", path: waka}}} =
               Delivery.open(%{key: "acme.waka", kind: "transporter"}, state)

      assert waka == Path.join([state, "sinks", "acme.waka.transporter.ndjson"])
    end

    test "a kind this build does not build is an error" do
      assert {:error, {:unsupported, "carrier-pigeon"}} =
               Delivery.open(%{key: "acme.odd", kind: "carrier-pigeon"}, "unused")
    end
  end

  describe "the state directory" do
    test "is named by the first state variable that is set, and an empty variable is unset" do
      env = %{"VF_STATE_DIR" => "", "XDG_STATE_HOME" => "xdg", "HOME" => "home-dir"}

      assert %PathEnv{vf_state_dir: nil, xdg_state_home: "xdg", home: "home-dir"} =
               Delivery.path_env(env)

      assert Delivery.state_dir(env) == {:ok, Path.join("xdg", "vf")}
    end

    test "without any state variable there is none, and the error names the variables" do
      assert {:error, {:unavailable, message}} = Delivery.state_dir(%{"PATH" => ""})
      assert message == "no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME"
    end
  end

  describe "a flush pass" do
    test "delivers the events in spool order", %{state: state} do
      events = Enum.map(1..6, &debug/1)
      write(state, Enum.take(events, 3))
      write(state, Enum.drop(events, 3))

      assert {:ok, %FlushReport{delivered: 6, failed: 0, stopped: false}} = flush(state, [fake()])

      assert_received {:fake_batch, "acme.fake", received}
      assert received == ids(events)
    end

    test "a refused batch keeps its events pending, and the next pass sends them", %{state: state} do
      events = Enum.map(1..4, &debug/1)
      write(state, events)
      refuse = fn _call -> {:error, {:io, :eio}} end

      assert {:ok, %FlushReport{delivered: 0, failed: 4, stopped: true}} =
               flush(state, [fake(refuse)])

      assert_received {:fake_batch, "acme.fake", refused}
      assert refused == ids(events)
      assert %State{cursor: 0, failures: 1} = read_state(state)

      assert {:ok, %FlushReport{delivered: 4, failed: 0, stopped: false}} =
               flush(state, [fake()])

      assert_received {:fake_batch, "acme.fake", resent}
      assert resent == ids(events)
    end

    test "a second pass sends only the events that are not yet delivered", %{state: state} do
      write(state, Enum.map(1..3, &debug/1))
      assert {:ok, %FlushReport{delivered: 3}} = flush(state, [fake()])
      assert_received {:fake_batch, "acme.fake", _first_three}

      second = Enum.map(4..5, &debug/1)
      write(state, second)

      assert {:ok, %FlushReport{delivered: 2, failed: 0, stopped: false}} = flush(state, [fake()])
      assert_received {:fake_batch, "acme.fake", sent}
      assert sent == ids(second)

      assert {:ok, %FlushReport{delivered: 0}} = flush(state, [fake()])
      refute_received {:fake_batch, _key, _ids}
    end

    test "D-2: a sink that refuses batch 2 leaves batch 2 pending, and the report is stopped", %{
      state: state
    } do
      events = Enum.map(1..30, &debug/1)
      write(state, events)

      refuse_second = fn
        2 -> {:error, {:io, :eio}}
        _call -> :ok
      end

      assert {:ok, %FlushReport{delivered: 25, failed: 5, stopped: true}} =
               flush(state, [fake(refuse_second)])

      assert_received {:fake_batch, "acme.fake", first_batch}
      assert_received {:fake_batch, "acme.fake", second_batch}
      assert first_batch == ids(Enum.take(events, 25))
      assert second_batch == ids(Enum.drop(events, 25))
      assert %State{cursor: 25, failures: 1} = read_state(state)

      assert {:ok, %FlushReport{delivered: 5, failed: 0, stopped: false}} =
               flush(state, [fake()])

      assert_received {:fake_batch, "acme.fake", pending}
      assert pending == ids(Enum.drop(events, 25))
    end

    test "D-1: ten pending waka events reach the transporter file as ten lines, and are settled",
         %{
           state: state
         } do
      write(state, Enum.map(1..10, &TestEvents.waka/1))
      {:ok, sink} = Delivery.open(%{key: "acme.waka", kind: "transporter"}, state)

      assert {:ok, %FlushReport{delivered: 10, failed: 0, stopped: false}} = flush(state, [sink])

      path = Path.join([state, "sinks", "acme.waka.transporter.ndjson"])
      assert length(String.split(File.read!(path), "\n", trim: true)) == 10

      assert {:ok, %FlushReport{delivered: 0}} = flush(state, [sink])
      assert length(String.split(File.read!(path), "\n", trim: true)) == 10
    end

    test "D-3: a live claim by another flusher means that sink sends nothing", %{state: state} do
      write(state, [debug(1)])
      lease = System.system_time(:second) + 60

      :ok =
        State.write(state, %State{
          key: "acme.fake",
          claimed_by: "another-flusher",
          lease_until: lease
        })

      assert {:ok, %FlushReport{delivered: 0, failed: 0, stopped: false}} = flush(state, [fake()])
      refute_received {:fake_batch, _key, _ids}
      assert %State{claimed_by: "another-flusher"} = read_state(state)
    end

    test "a claim whose lease has run out does not block the pass", %{state: state} do
      write(state, [debug(1)])
      expired = System.system_time(:second) - 1

      :ok = State.write(state, %State{key: "acme.fake", claimed_by: "gone", lease_until: expired})

      assert {:ok, %FlushReport{delivered: 1}} = flush(state, [fake()])
      assert %State{claimed_by: nil, lease_until: nil, cursor: 1} = read_state(state)
    end

    test "D-4: a crash after the sink wrote and before the settle redelivers the rows next pass",
         %{
           state: state
         } do
      events = [debug(1), debug(2)]
      write(state, events)
      crash = fn _call -> raise "the flush crashed after the write" end

      assert_raise RuntimeError, "the flush crashed after the write", fn ->
        flush(state, [fake(crash)])
      end

      assert_received {:fake_batch, "acme.fake", crashed_ids}
      assert crashed_ids == ids(events)
      assert %State{cursor: 0, claimed_by: nil, lease_until: nil} = read_state(state)

      assert {:ok, %FlushReport{delivered: 2}} = flush(state, [fake()])
      assert_received {:fake_batch, "acme.fake", ^crashed_ids}
    end

    test "D-6: a sink whose breaker is open is skipped, and nothing is sent", %{state: state} do
      write(state, [debug(1)])
      open_until = System.system_time(:second) + 100
      :ok = State.write(state, %State{key: "acme.fake", breaker_until: open_until, failures: 5})

      assert {:ok, %FlushReport{delivered: 0, failed: 0, stopped: false}} = flush(state, [fake()])
      refute_received {:fake_batch, _key, _ids}
      assert %State{breaker_until: ^open_until, cursor: 0} = read_state(state)
    end

    test "D-13: a retry clears an open breaker, and the sink is attempted at once", %{
      state: state
    } do
      write(state, [debug(1)])
      open_until = System.system_time(:second) + 100
      :ok = State.write(state, %State{key: "acme.fake", breaker_until: open_until, failures: 5})

      assert {:ok, %FlushReport{delivered: 1, stopped: false}} =
               flush(state, [fake()], :now, :retry_now)

      assert_received {:fake_batch, "acme.fake", _ids}
      assert %State{breaker_until: nil, failures: 0, cursor: 1} = read_state(state)
    end

    test "the breaker opens at the fifth refusal in a row, and a delivery clears the count", %{
      state: state
    } do
      write(state, [debug(1)])
      refuse = fn _call -> {:error, {:io, :eio}} end

      for expected <- 1..4 do
        assert {:ok, %FlushReport{failed: 1, stopped: true}} = flush(state, [fake(refuse)])
        assert %State{failures: ^expected, breaker_until: nil} = read_state(state)
      end

      assert {:ok, %FlushReport{failed: 1}} = flush(state, [fake(refuse)])
      assert %State{failures: 5, breaker_until: until} = read_state(state)
      assert_in_delta until, System.system_time(:second) + 30, 5

      assert {:ok, %FlushReport{delivered: 0, failed: 0, stopped: false}} = flush(state, [fake()])

      assert {:ok, %FlushReport{delivered: 1, stopped: false}} =
               flush(state, [fake()], :now, :retry_now)

      assert %State{failures: 0, breaker_until: nil, cursor: 1} = read_state(state)
    end

    test "a budget that is already spent stops before the first window, and reports stopped", %{
      state: state
    } do
      write(state, [debug(1)])

      assert {:ok, %FlushReport{delivered: 0, failed: 0, stopped: true}} =
               Pass.run(spool(state), [fake()], :normal, 0)

      refute_received {:fake_batch, _key, _ids}
      assert %State{cursor: 0} = read_state(state)
    end

    test "no sinks means nothing is sent", %{state: state} do
      write(state, [debug(1)])
      assert {:ok, %FlushReport{delivered: 0, failed: 0, stopped: false}} = flush(state, [])
    end

    test "a spool whose segment cannot be read is an error", %{state: state} do
      write(state, [debug(1)])
      segment = Path.join([state, "spool", "segments", "events.ndjson"])
      File.rm!(segment)
      File.mkdir_p!(segment)

      assert {:error, {:spool, {:io, :eisdir}}} = flush(state, [fake()])
    end

    test "a sink state that cannot be written is an error, and nothing is sent", %{state: state} do
      write(state, [debug(1)])
      File.write!(Path.join(state, "sink-state"), "not a directory")

      assert {:error, {:io, _reason}} = flush(state, [fake()])
      refute_received {:fake_batch, _key, _ids}
    end

    test "a sink state document that cannot be read counts as nothing settled", %{state: state} do
      events = [debug(1), debug(2)]
      write(state, events)
      File.mkdir_p!(Path.join(state, "sink-state"))
      File.write!(Path.join([state, "sink-state", "acme.fake.json"]), "{not json")

      assert {:ok, %FlushReport{delivered: 2}} = flush(state, [fake()])
      assert_received {:fake_batch, "acme.fake", sent}
      assert sent == ids(events)
    end
  end
end
