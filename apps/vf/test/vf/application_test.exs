defmodule Vf.ApplicationTest do
  use ExUnit.Case, async: true

  test "Vf.Run.Supervisor runs Vf.Exec.Supervisor as its only child" do
    assert [{_id, pid, :supervisor, _modules}] = Supervisor.which_children(Vf.Run.Supervisor)
    assert pid == Process.whereis(Vf.Exec.Supervisor)
  end
end
