# Vf.Exec runs every tool under this supervisor. The caller starts it (ADR-E16).
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
