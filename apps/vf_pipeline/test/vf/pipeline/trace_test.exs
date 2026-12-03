defmodule Vf.Pipeline.TraceTest do
  use ExUnit.Case, async: true

  alias Vf.Pipeline.Trace

  @allowed_keys ~w(vf.command process.exit.code service.name service.version)

  test "PL-18: the OTLP payload holds only the command, the exit code, the duration and the service values" do
    run =
      Trace.start("commit", [
        "git",
        "commit",
        "-C",
        "/work/repo",
        "--branch",
        "feature/private",
        "9f8e7d6c"
      ])

    trace = Trace.finish(run, 0, "0.1.0")

    assert trace.command == "commit"
    assert trace.exit_code == 0
    assert trace.duration_ms >= 0

    assert attribute_keys([trace.traces, trace.logs, trace.metrics]) |> Enum.uniq() |> Enum.sort() ==
             Enum.sort(@allowed_keys)

    payload = JSON.encode!([trace.traces, trace.logs, trace.metrics])
    refute payload =~ "/work/repo"
    refute payload =~ "feature/private"
    refute payload =~ "9f8e7d6c"
  end

  test "the payload carries the run's span, its attributes and the duration metric" do
    trace = Trace.start("status", ["status"]) |> Trace.finish(130, "0.1.0")

    assert [%{"resource" => resource, "scopeSpans" => [%{"spans" => [span]}]}] =
             trace.traces["resourceSpans"]

    assert span["name"] == "vf.command"
    assert span["attributes"] |> Enum.map(& &1["key"]) == ["vf.command", "process.exit.code"]

    assert [
             %{"key" => "service.name"},
             %{"key" => "service.version", "value" => %{"stringValue" => "0.1.0"}}
           ] =
             resource["attributes"]

    assert [%{"scopeMetrics" => [%{"metrics" => [metric]}]}] = trace.metrics["resourceMetrics"]
    assert metric["name"] == "vf.command.duration"
    assert metric["gauge"]["dataPoints"] |> hd() |> Map.fetch!("attributes") |> length() == 2
    assert trace.logs == %{"resourceLogs" => []}
  end

  defp attribute_keys(value) when is_map(value) do
    own = if Map.has_key?(value, "key"), do: [value["key"]], else: []
    own ++ Enum.flat_map(Map.values(value), &attribute_keys/1)
  end

  defp attribute_keys(list) when is_list(list), do: Enum.flat_map(list, &attribute_keys/1)
  defp attribute_keys(_scalar), do: []
end
