defmodule Vf.Delivery.State do
  @moduledoc """
  The delivery state of one sink: `<state>/sink-state/<key>.json`, one JSON document per sink (ADR-E14).

  The document holds the `cursor`, the number of spool events the sink has settled, in spool order.
  It holds the failures in a row and the breaker that they open, and the claim of the pass that is
  sending: `claimed_by`, with the `lease_until` that ends it.

  A missing or unreadable document reads as the default, nothing settled. That sends the events again
  at worst, which is the at-least-once contract (I1, I4).
  """

  alias Vf.Delivery.Files

  defstruct key: nil,
            cursor: 0,
            failures: 0,
            breaker_until: nil,
            claimed_by: nil,
            lease_until: nil

  @type t :: %__MODULE__{
          key: String.t() | nil,
          cursor: non_neg_integer(),
          failures: non_neg_integer(),
          breaker_until: integer() | nil,
          claimed_by: String.t() | nil,
          lease_until: integer() | nil
        }

  @doc "Reads the state of the sink `key` under `state_dir`."
  @spec read(Path.t(), String.t()) :: t()
  def read(state_dir, key) do
    with {:ok, text} <- File.read(path(state_dir, key)),
         {:ok, %{} = object} <- JSON.decode(text) do
      from_object(key, object)
    else
      _missing_or_unreadable -> %__MODULE__{key: key}
    end
  end

  @doc "Writes the state under `state_dir`, atomically."
  @spec write(Path.t(), t()) :: :ok | {:error, {:io, term()}}
  def write(state_dir, %__MODULE__{key: key} = state) do
    Files.replace(path(state_dir, key), JSON.encode!(to_object(state)))
  end

  defp path(state_dir, key), do: Path.join([state_dir, "sink-state", key <> ".json"])

  defp from_object(key, object) do
    %__MODULE__{
      key: key,
      cursor: Map.get(object, "cursor", 0),
      failures: Map.get(object, "failures", 0),
      breaker_until: Map.get(object, "breaker_until"),
      claimed_by: Map.get(object, "claimed_by"),
      lease_until: Map.get(object, "lease_until")
    }
  end

  defp to_object(%__MODULE__{} = state) do
    %{
      "key" => state.key,
      "cursor" => state.cursor,
      "failures" => state.failures,
      "breaker_until" => state.breaker_until,
      "claimed_by" => state.claimed_by,
      "lease_until" => state.lease_until
    }
  end
end
