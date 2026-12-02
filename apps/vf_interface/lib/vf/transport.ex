defmodule Vf.Transport do
  @moduledoc """
  Behaviour for a transporter (vf_interface §10). `send/2` takes at most 25 items
  (T-I3) and returns one ack for each item it handled. An item is done only after an
  `accepted` or `duplicate` ack for its id (T-I1).

  Items are heartbeat items of the transporter protocol, as maps. The protocol is the
  contract with the external transporter program (§10.2). Implementations: the Exec
  adapter, a stub in this build, and a test fake.
  """

  @type transport_error ::
          {:unavailable, retry_after_ms :: non_neg_integer() | nil}
          | {:failed, String.t()}
          | :timeout
          | {:not_available, String.t()}

  @callback name(transporter :: term()) :: String.t()
  @callback send(transporter :: term(), items :: [map()]) ::
              {:ok, [Vf.Transport.Ack.t()]} | {:error, transport_error()}
end
