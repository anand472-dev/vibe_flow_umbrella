defmodule Vf.Flow.StepsTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.Steps

  defp step(test, event) do
    send(test, event)
    :ok
  end

  test "runs every step in order, and undoes nothing when all succeed" do
    test = self()

    steps = [
      {fn -> step(test, {:do, 1}) end, fn -> send(test, {:undo, 1}) end},
      {fn -> step(test, {:do, 2}) end, fn -> send(test, {:undo, 2}) end}
    ]

    assert :ok = Steps.run(steps)
    assert_received {:do, 1}
    assert_received {:do, 2}
    refute_received {:undo, _step}
  end

  test "a failing step undoes the steps before it, last first, and returns its error" do
    test = self()

    steps = [
      {fn -> step(test, {:do, 1}) end, fn -> send(test, {:undo, 1}) end},
      {fn -> step(test, {:do, 2}) end, fn -> send(test, {:undo, 2}) end},
      {fn -> {:error, :boom} end, fn -> send(test, {:undo, 3}) end},
      {fn -> step(test, {:do, 4}) end, fn -> send(test, {:undo, 4}) end}
    ]

    assert {:error, :boom} = Steps.run(steps)
    assert_received {:undo, 2}
    assert_received {:undo, 1}
    refute_received {:undo, 3}
    refute_received {:do, 4}
  end

  test "no steps is success" do
    assert :ok = Steps.run([])
  end
end
