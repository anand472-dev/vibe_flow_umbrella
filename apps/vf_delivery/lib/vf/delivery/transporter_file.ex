defmodule Vf.Delivery.TransporterFile do
  @moduledoc """
  The `transporter` sink (C05, C21, ADR-0003): writes each `waka` event to a file that the custom
  transporter reads. The file is NDJSON, one line per item, and an item is the transporter's input line:
  `{"id": "<event id>:0", "seq": 0, "machine", "actor", "heartbeat"}`.

  The heartbeat is the event's stored payload, the WakaTime body with the `vf` extension, so nothing
  calls the heartbeat builder at flush time. There is one heartbeat per `waka` event, so `seq` is 0 (C20).
  No network request is made in this build, and the child process that would run the transporter is
  post-MVP. Other kinds are not this sink's, and a window that holds none writes nothing.
  """

  @behaviour Vf.Delivery.Sink

  alias Vf.Delivery.Files
  alias Vf.Schema.Envelope

  defstruct [:key, :path]

  @type t :: %__MODULE__{key: String.t(), path: Path.t()}

  @impl true
  def kind(_sink), do: "transporter"

  @impl true
  def key(%__MODULE__{key: key}), do: key

  @impl true
  def send(%__MODULE__{path: path}, batch) do
    lines = for %Envelope{data: {:waka, _heartbeat}} = envelope <- batch, do: item(envelope)
    Files.append(path, lines)
  end

  defp item(%Envelope{id: id} = envelope) do
    object = envelope |> Envelope.to_json() |> JSON.decode!()

    JSON.encode!(%{
      "id" => id <> ":0",
      "seq" => 0,
      "machine" => object["machine"],
      "actor" => object["actor"],
      "heartbeat" => object["data"]
    })
  end
end
