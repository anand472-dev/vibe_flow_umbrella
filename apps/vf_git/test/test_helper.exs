# Every test runs under a temporary HOME and global git configuration, so no user setting reaches a
# test or changes. Vf.Exec clears the environment of each git process and keeps HOME and XDG_CONFIG_HOME,
# so the git processes of the wrapper read the global file at $HOME/.gitconfig. GIT_CONFIG_GLOBAL is the
# same file, so a test that writes the global config with git writes the file the wrapper reads.
home =
  Vf.TestRepo.Tmp.dir("vf_git_home_")

File.mkdir_p!(home)
System.put_env("HOME", home)
System.put_env("XDG_CONFIG_HOME", Path.join(home, "config"))
System.put_env("GIT_CONFIG_GLOBAL", Path.join(home, ".gitconfig"))
System.put_env("GIT_CONFIG_NOSYSTEM", "1")
System.at_exit(fn _status -> File.rm_rf!(home) end)

# Vf.Git.Wrapper runs every git process under Vf.Exec, which needs this supervisor (ADR-E16).
# The umbrella runs every app's tests in one VM, so start it only once.
case Task.Supervisor.start_link(name: Vf.Exec.Supervisor) do
  {:ok, _pid} -> :ok
  {:error, {:already_started, _pid}} -> :ok
end

ExUnit.start()
