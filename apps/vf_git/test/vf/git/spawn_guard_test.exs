defmodule Vf.Git.SpawnGuardTest do
  use ExUnit.Case, async: true

  # NFR-E4: Vf.Exec is the one place that starts an operating-system process.
  test "no module in this app starts a process except Vf.Exec" do
    offenders =
      "lib/**/*.ex"
      |> Path.wildcard()
      |> Enum.reject(&(&1 == "lib/vf/exec.ex"))
      |> Enum.filter(fn file -> File.read!(file) =~ ~r/System\.cmd\(|Port\.open\(/ end)

    assert offenders == []
  end
end
