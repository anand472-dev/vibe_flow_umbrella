defmodule Vf.Pipeline.Trace do
  @moduledoc """
  The trace of one run (D2): the run's span and its duration, as OTLP/JSON, in the `trace` event.

  The payload holds the command name, the exit code, the duration, and the service name and version,
  and nothing else. It has no repository, branch, worktree or human (I3, PL-17, PL-18). The arguments
  of the run are held with it and never copied into the payload, so a path, a branch or a commit in
  them cannot reach the software telemetry stream.
  """

  alias Vf.Schema.Kinds

  @service "vf"
  @span_name "vf.command"
  @duration_metric "vf.command.duration"

  @enforce_keys [:command, :argv, :started_ns]
  defstruct [:command, :argv, :started_ns]

  @type t :: %__MODULE__{command: String.t(), argv: [String.t()], started_ns: integer()}

  @doc "Starts the trace of a run of `command`, with the arguments `argv`, now."
  @spec start(String.t(), [String.t()]) :: t()
  def start(command, argv) do
    %__MODULE__{command: command, argv: argv, started_ns: System.system_time(:nanosecond)}
  end

  @doc """
  Ends the trace of `run` with `exit_code`, and returns the `trace` payload. `vf_version` is the
  service version written in the OTLP resource.
  """
  @spec finish(t(), non_neg_integer(), String.t()) :: Kinds.Trace.t()
  def finish(%__MODULE__{} = run, exit_code, vf_version) do
    ended_ns = System.system_time(:nanosecond)

    attributes = [
      string_attr("vf.command", run.command),
      int_attr("process.exit.code", exit_code)
    ]

    resource = %{"attributes" => resource_attributes(vf_version)}
    scope = %{"name" => @service}

    %Kinds.Trace{
      command: run.command,
      exit_code: exit_code,
      duration_ms: div(ended_ns - run.started_ns, 1_000_000),
      traces: %{
        "resourceSpans" => [
          %{
            "resource" => resource,
            "scopeSpans" => [
              %{"scope" => scope, "spans" => [span(run.started_ns, ended_ns, attributes)]}
            ]
          }
        ]
      },
      logs: %{"resourceLogs" => []},
      metrics: %{
        "resourceMetrics" => [
          %{
            "resource" => resource,
            "scopeMetrics" => [
              %{
                "scope" => scope,
                "metrics" => [metric(run, ended_ns, attributes)]
              }
            ]
          }
        ]
      }
    }
  end

  defp span(started_ns, ended_ns, attributes) do
    %{
      "traceId" => random_hex(16),
      "spanId" => random_hex(8),
      "name" => @span_name,
      "kind" => 1,
      "startTimeUnixNano" => Integer.to_string(started_ns),
      "endTimeUnixNano" => Integer.to_string(ended_ns),
      "attributes" => attributes
    }
  end

  defp metric(run, ended_ns, attributes) do
    data_point = %{
      "startTimeUnixNano" => Integer.to_string(run.started_ns),
      "timeUnixNano" => Integer.to_string(ended_ns),
      "asInt" => Integer.to_string(div(ended_ns - run.started_ns, 1_000_000)),
      "attributes" => attributes
    }

    %{"name" => @duration_metric, "unit" => "ms", "gauge" => %{"dataPoints" => [data_point]}}
  end

  defp resource_attributes(vf_version) do
    [string_attr("service.name", @service), string_attr("service.version", vf_version)]
  end

  defp string_attr(key, value), do: %{"key" => key, "value" => %{"stringValue" => value}}

  defp int_attr(key, value),
    do: %{"key" => key, "value" => %{"intValue" => Integer.to_string(value)}}

  defp random_hex(bytes), do: bytes |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
end
