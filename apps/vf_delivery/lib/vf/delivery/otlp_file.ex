defmodule Vf.Delivery.OTLPFile do
  @moduledoc """
  The `otlp` sink (C05, ADR-0003): writes the OTLP/JSON of each `trace` event to a file under the state
  directory, one line per trace, as `{"id", "traces", "logs", "metrics"}`. The export is written, not
  sent: this build makes no network request. The envelope has no git data (C06 I3), so neither does the file.

  Other kinds are not this sink's. A window that holds none writes nothing, and it is still settled.
  """

  @behaviour Vf.Delivery.Sink

  alias Vf.Delivery.Files
  alias Vf.Schema.Envelope

  defstruct [:key, :path]

  @type t :: %__MODULE__{key: String.t(), path: Path.t()}

  @impl true
  def kind(_sink), do: "otlp"

  @impl true
  def key(%__MODULE__{key: key}), do: key

  @impl true
  def send(%__MODULE__{path: path}, batch) do
    lines = for %Envelope{id: id, data: {:trace, trace}} <- batch, do: export(id, trace)
    Files.append(path, lines)
  end

  defp export(id, trace) do
    JSON.encode!(%{
      "id" => id,
      "traces" => trace.traces,
      "logs" => trace.logs,
      "metrics" => trace.metrics
    })
  end
end
