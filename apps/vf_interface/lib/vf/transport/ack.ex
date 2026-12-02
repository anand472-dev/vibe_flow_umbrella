defmodule Vf.Transport.Ack do
  @moduledoc """
  The acknowledgement a transporter gives for one item (vf_interface §10.1).

  `accepted` and `duplicate` mean the row is delivered. `retry` keeps it pending with
  backoff, and `rejected` dead-letters it (§10.2).
  """

  defstruct [:id, :status, :reason]

  @type t :: %__MODULE__{
          id: String.t(),
          status: :accepted | :duplicate | :retry | :rejected,
          reason: String.t() | nil
        }
end
