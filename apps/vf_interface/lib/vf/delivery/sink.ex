defmodule Vf.Delivery.Sink do
  @moduledoc """
  Behaviour for a delivery sink (vf_interface §8).

  A batch holds events as maps, the envelope of the event schema. `send/2`
  returns `:ok` only after the batch is durably written, and a sink never removes an
  event (S-I1, S-I2). The sink kinds are `otlp` and `transporter`, and there is no
  generic file kind.
  """

  @type sink_error :: {atom(), term()}

  @callback kind(sink :: struct()) :: String.t()
  @callback key(sink :: struct()) :: String.t()
  @callback send(sink :: struct(), batch :: [map()]) :: :ok | {:error, sink_error()}
end
