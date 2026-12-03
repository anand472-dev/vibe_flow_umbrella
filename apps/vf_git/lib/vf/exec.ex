defmodule Vf.Exec do
  @moduledoc """
  The one place this build starts an operating-system process (NFR-E4, ADR-E17).

  `run/3` runs a binary with arguments in a task of `Vf.Exec.Supervisor`, a
  `Task.Supervisor` that the caller starts. The process gets a cleared environment:
  only the variables in `@allowlist` and the `:env` the caller gives (ADR-E15). When
  the timeout passes, the process is killed with SIGKILL, so it does not keep running.
  The children that a process starts are not reached (ADR-E06).

  A call that cannot start its process returns `{:error, reason}`. It does not raise.
  The timeout is enforced inside the task, so `run/3` always returns.
  """

  @allowlist ~w(PATH HOME USER LOGNAME LANG LC_ALL LC_CTYPE TMPDIR SSH_AUTH_SOCK XDG_CONFIG_HOME)
  @default_timeout 30_000

  @typedoc "The output and exit code of a process that finished."
  @type result :: {:ok, {String.t(), non_neg_integer()}} | {:error, term()}

  @doc """
  Runs `binary` with `args`. Options are the ones `Git.Config.cmd_opts/1` builds:
  `:timeout` in milliseconds, `:cd`, `:env` and `:stderr_to_stdout`. A process that
  exits with a non-zero code is still `{:ok, _}`.

  The `:input` option is not supported, because a port cannot close the stdin of its
  process alone, and it returns `{:error, :stdin_unsupported}`.
  """
  @spec run(String.t(), [String.t()], keyword()) :: result()
  def run(binary, args, opts \\ []) do
    cond do
      Keyword.has_key?(opts, :input) ->
        {:error, :stdin_unsupported}

      not directory?(Keyword.get(opts, :cd)) ->
        # The emulator would print "Could not cd" to stderr for a directory that is missing, so the
        # check comes first and the error is returned instead.
        {:error, {:spawn, "cannot change to directory #{Keyword.fetch!(opts, :cd)}"}}

      true ->
        timeout = Keyword.get(opts, :timeout, @default_timeout)

        Vf.Exec.Supervisor
        |> Task.Supervisor.async_nolink(fn -> exec(binary, args, opts, timeout) end)
        |> Task.await(:infinity)
    end
  end

  defp directory?(nil), do: true
  defp directory?(dir), do: File.dir?(dir)

  defp exec(binary, args, opts, timeout) do
    port = Port.open({:spawn_executable, binary}, port_options(args, opts))
    collect(port, System.monotonic_time(:millisecond) + timeout, [])
  rescue
    error in [ErlangError, ArgumentError] -> {:error, {:spawn, Exception.message(error)}}
  end

  defp collect(port, deadline, chunks) do
    remaining = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} -> collect(port, deadline, [chunks | data])
      {^port, {:exit_status, code}} -> {:ok, {IO.iodata_to_binary(chunks), code}}
    after
      remaining ->
        _killed = kill(port)
        {:error, :timeout}
    end
  end

  # The port belongs to this task, so it closes when the task returns after the kill.
  defp kill(port) do
    with {:os_pid, pid} <- Port.info(port, :os_pid) do
      System.cmd("kill", ["-KILL", Integer.to_string(pid)], stderr_to_stdout: true)
    end
  end

  defp port_options(args, opts) do
    base = [:binary, :exit_status, :stderr_to_stdout, args: args, env: env(opts)]

    case Keyword.get(opts, :cd) do
      nil -> base
      dir -> [{:cd, dir} | base]
    end
  end

  # The inherited variables are unset, except the allowlist and the caller's `:env`.
  defp env(opts) do
    given = Keyword.get(opts, :env, [])
    given_names = Enum.map(given, fn {name, _value} -> name end)

    inherited =
      for {name, _value} <- System.get_env(),
          name not in @allowlist,
          name not in given_names,
          do: {name, false}

    allowed =
      Enum.flat_map(@allowlist, fn name ->
        case System.get_env(name) do
          nil -> []
          value -> [{name, value}]
        end
      end)

    (inherited ++ Enum.reject(allowed, fn {name, _} -> name in given_names end) ++ given)
    |> Enum.map(fn
      {name, false} -> {String.to_charlist(name), false}
      {name, value} -> {String.to_charlist(name), String.to_charlist(value)}
    end)
  end
end
