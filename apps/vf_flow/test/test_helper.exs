# Vf.Exec runs every git process under this supervisor. The caller starts it (ADR-E16).
# The umbrella runs every app's tests in one VM, so start it only once.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
