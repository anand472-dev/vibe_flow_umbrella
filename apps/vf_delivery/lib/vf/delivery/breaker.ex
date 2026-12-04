defmodule Vf.Delivery.Breaker do
  @moduledoc """
  The breaker of a sink (C05, design §11.3). A sink that fails five passes in a row is skipped for
  `30 · 2^(failures − 5)` seconds, capped at 3600. Fewer failures open nothing, so the sink is tried
  again on the next pass.
  """

  @threshold 5
  @cap 3600

  @doc "Seconds that the breaker stays open after `failures` failures in a row. Zero means it stays closed."
  @spec open_seconds(non_neg_integer()) :: non_neg_integer()
  def open_seconds(failures) when failures < @threshold, do: 0
  def open_seconds(failures), do: min(@cap, 30 * Integer.pow(2, failures - @threshold))
end
