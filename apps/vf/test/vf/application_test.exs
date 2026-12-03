defmodule Vf.ApplicationTest do
  use ExUnit.Case, async: true

  test "Vf.Run.Supervisor runs the interrupt flag, the collector and the exec supervisor" do
    pids = for {_id, pid, _type, _modules} <- Supervisor.which_children(Vf.Run.Supervisor), do: pid

    assert length(pids) == 3
    assert Process.whereis(Vf.Interrupt) in pids
    assert Process.whereis(Vf.Telemetry.Collector) in pids
    assert Process.whereis(Vf.Exec.Supervisor) in pids
  end
end
