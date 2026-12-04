# Every test runs under a temporary HOME, so no user git setting reaches a test. Vf.Exec keeps HOME and
# XDG_CONFIG_HOME for each git process, so the wrapper reads the global file at $HOME/.gitconfig.
home = Vf.TestRepo.Tmp.dir("vf_commit_home_")
File.mkdir_p!(home)
System.put_env("HOME", home)
System.put_env("GIT_CONFIG_NOSYSTEM", "1")
System.at_exit(fn _status -> File.rm_rf!(home) end)

# Vf.Git.Wrapper and the commit agent run processes under Vf.Exec, which needs this supervisor (ADR-E16).
# The umbrella runs every app's tests in one VM, so start it only once.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
