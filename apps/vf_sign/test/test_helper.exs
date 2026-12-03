# Every test runs under a temporary HOME and git configuration, so no user setting reaches a test
# or changes. Vf.Exec clears the environment of each git process and keeps HOME, so the git
# processes of the wrapper read this HOME too.
home =
  Path.join(
    System.tmp_dir!(),
    "vf_sign_home_#{System.unique_integer([:positive])}_#{System.os_time()}"
  )

File.mkdir_p!(home)
System.put_env("HOME", home)
System.put_env("XDG_CONFIG_HOME", Path.join(home, "config"))
System.put_env("GIT_CONFIG_GLOBAL", Path.join(home, "gitconfig"))
System.put_env("GIT_CONFIG_NOSYSTEM", "1")
System.at_exit(fn _status -> File.rm_rf!(home) end)

# Vf.Git.Wrapper runs every git process under Vf.Exec, which needs this supervisor (ADR-E16).
# The umbrella runs every app's tests in one VM, so start it only once.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
