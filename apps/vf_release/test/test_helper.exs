# Vf.Application starts Vf.Exec.Supervisor (ADR-E16). The git wrapper runs through it, so the tests
# start it here, unless the VM already has it.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
