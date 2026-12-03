defmodule Vf.Pipeline.Reflog do
  @moduledoc """
  The reflog message of a ref transaction that a run makes: `vf: <command> <id>` (C15, R-5).

  The id is the command event's id, which the pipeline mints before `act` and never changes (I1, I2),
  so a reflog entry names the event that recorded it.
  """

  @doc "Returns the reflog message for `command`, run under the command event `event_id`."
  @spec message(String.t(), String.t()) :: String.t()
  def message(command, event_id), do: "vf: #{command} #{event_id}"
end
