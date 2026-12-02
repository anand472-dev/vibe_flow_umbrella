defmodule Vf.Delivery.Sink do
  @moduledoc """
  Behaviour for a delivery sink.
  Implementations: `Vf.Delivery.OTLPFile`, `Vf.Delivery.TransporterFile`, and a test fake.
  """

  @type sink_error :: {atom(), term()}

  @callback kind(sink :: struct()) :: String.t()
  @callback key(sink :: struct()) :: String.t()
  @callback send(sink :: struct(), batch :: [Vf.Schema.Envelope.t()]) ::
              :ok | {:error, sink_error()}
end
