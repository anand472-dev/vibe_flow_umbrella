defmodule Vf.Transport.ExecTest do
  use ExUnit.Case, async: true

  alias Vf.Transport.Exec

  # IF-6: the live transporter refuses every batch with not_available, and starts nothing.
  test "IF-6: send refuses every batch with not_available" do
    assert Exec.send(:transporter, [%{id: "a"}]) ==
             {:error, {:not_available, "the live transporter is not built in this build"}}
  end

  test "the adapter names itself" do
    assert Exec.name(:transporter) == "exec"
  end

  test "the adapter implements the transporter behaviour" do
    assert Vf.Transport in (Exec.module_info(:attributes)[:behaviour] || [])
  end
end
