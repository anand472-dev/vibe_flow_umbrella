defmodule Vf.Delivery.FlushReport do
  @moduledoc """
  The result of a flush pass (C05).

  `delivered` counts the events that a sink settled, summed over the sinks, so an event that two
  sinks take is counted twice. `failed` counts the events of a batch that a sink refused: they stay
  pending. `stopped` is true when a sink refused a batch, or when the budget of a background pass ran out.
  """

  defstruct delivered: 0, failed: 0, stopped: false

  @type t :: %__MODULE__{
          delivered: non_neg_integer(),
          failed: non_neg_integer(),
          stopped: boolean()
        }
end
