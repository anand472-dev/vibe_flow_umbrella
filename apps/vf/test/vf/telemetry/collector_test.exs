defmodule Vf.Telemetry.CollectorTest do
  use ExUnit.Case, async: true

  alias Vf.Telemetry.Collector

  setup do
    name = :"collector_#{Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)}"
    start_supervised!({Collector, name: name})

    %{server: name}
  end

  test "events come back oldest first, with their kinds", %{server: server} do
    Collector.record(server, :span, "run")
    Collector.record(server, :log, "started")
    Collector.record(server, :metric, {:duration_ms, 12})

    assert Collector.events(server) == [span: "run", log: "started", metric: {:duration_ms, 12}]
  end

  test "a collector with no events returns none", %{server: server} do
    assert Collector.events(server) == []
  end

  test "an unknown kind is refused", %{server: server} do
    # The kind is built at run time, so the type checker does not flag the unknown literal.
    unknown = String.to_atom("trace")
    assert_raise FunctionClauseError, fn -> Collector.record(server, unknown, "x") end
  end
end
