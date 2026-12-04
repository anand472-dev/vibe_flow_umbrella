defmodule Vf.Delivery.BreakerTest do
  use ExUnit.Case, async: true

  alias Vf.Delivery.Breaker

  test "D-5: the breaker stays closed for the first four failures" do
    for failures <- 0..4 do
      assert Breaker.open_seconds(failures) == 0, "failures #{failures}"
    end
  end

  test "D-5: from the fifth failure the breaker opens for 30 * 2^(failures - 5) seconds, capped at 3600" do
    expected = [30, 60, 120, 240, 480, 960, 1920, 3600]

    for {seconds, offset} <- Enum.with_index(expected) do
      assert Breaker.open_seconds(5 + offset) == seconds, "failures #{5 + offset}"
    end
  end

  test "D-5: the table for failures 1 to 12 is the formula, capped at 3600 seconds" do
    table = for failures <- 1..12, do: Breaker.open_seconds(failures)

    assert table == [0, 0, 0, 0, 30, 60, 120, 240, 480, 960, 1920, 3600]
    assert Enum.max(table) == 3600
  end
end
