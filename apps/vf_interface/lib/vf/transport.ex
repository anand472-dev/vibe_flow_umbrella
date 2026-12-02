defmodule Vf.Transport do
  @moduledoc """
  Behaviour for a transporter. `send/2` takes at most 25 items (the WakaTime bulk limit) and returns one ack per item it handled.
  """

  @type transport_error ::
          {:unavailable, retry_after_ms :: non_neg_integer() | nil}
          | {:failed, String.t()}
          | :timeout

  @callback name(transporter :: term()) :: String.t()
  @callback send(transporter :: term(), items :: [Vf.Waka.Item.t()]) ::
              {:ok, [Vf.Transport.Ack.t()]} | {:error, transport_error()}
end

defmodule Vf.Transport.Ack do
  @moduledoc "One acknowledgement per item a transporter handled."

  @type t :: %__MODULE__{
          id: String.t(),
          status: :accepted | :duplicate | :retry | :rejected,
          reason: String.t() | nil
        }

  defstruct [:id, :status, :reason]
end
