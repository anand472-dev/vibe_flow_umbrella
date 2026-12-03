# Vf.Application starts Vf.Exec.Supervisor (ADR-E16). Start it here only when the tests run
# with --no-start; otherwise this is a no-op.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
