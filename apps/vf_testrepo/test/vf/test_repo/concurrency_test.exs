defmodule Vf.TestRepoConcurrencyTest do
  # Forgets the template, so it must not run beside the other tests of this app.
  use ExUnit.Case, async: false

  test "concurrent first callers build one template, and all of them get it" do
    Vf.TestRepo.reset()

    paths =
      1..8
      |> Enum.map(fn _ -> Task.async(&Vf.TestRepo.template/0) end)
      |> Enum.map(&Task.await(&1, 60_000))

    assert paths |> Enum.uniq() |> length() == 1
  end
end
