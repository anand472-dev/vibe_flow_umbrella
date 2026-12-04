defmodule Vf.Delivery.Kick do
  @moduledoc """
  The flush kick (C05, ADR-E07): starts `vf flush --background` as a detached process, from `/bin/sh`.

  The kick starts only when all of these hold: `VF_NO_FLUSH` is not `1`, no live flush holds the lock,
  some declared sink has events it has not settled, and a `vf` program is on the `PATH` of the environment.
  The child's standard streams go to `/dev/null`, and `nohup` keeps it running after the run exits. The
  kick does not wait for the child, and it does not report a failure, so the run's exit code never changes
  (NFR-E10).
  """

  alias Vf.Config
  alias Vf.Delivery
  alias Vf.Delivery.{Lock, State}
  alias Vf.Spool

  @doc "Starts the background flush when it is due, and returns `:ok` in every case."
  @spec run(%{String.t() => String.t()}) :: :ok
  def run(env) do
    with false <- Map.get(env, "VF_NO_FLUSH") == "1",
         {:ok, state_dir} <- Delivery.state_dir(env),
         false <- Lock.held?(state_dir),
         true <- due?(env, state_dir),
         exe when is_binary(exe) <- find_vf(env) do
      spawn_background(exe)
    end

    :ok
  end

  defp due?(env, state_dir) do
    with {:ok, %Spool{} = spool} <- Spool.open_spool_read_only(Delivery.path_env(env)),
         {:ok, events} <- Spool.read_events(spool),
         {:ok, load} <- Config.sinks(Config.user_file(env)) do
      now = System.system_time(:second)

      Enum.any?(load.sinks, fn %{key: key} ->
        pending?(State.read(state_dir, key), length(events), now)
      end)
    else
      _nothing_due -> false
    end
  end

  # A sink with an open breaker is not due until the breaker closes, so no process starts for it.
  defp pending?(%State{} = state, total, now) do
    state.cursor < total and (state.breaker_until || 0) <= now
  end

  defp find_vf(env) do
    env
    |> Map.get("PATH", "")
    |> String.split(":", trim: true)
    |> Enum.map(&Path.join(&1, "vf"))
    |> Enum.find(&File.regular?/1)
  end

  defp spawn_background(exe) do
    command = "nohup #{quote_argument(exe)} flush --background </dev/null >/dev/null 2>&1 &"
    Port.open({:spawn_executable, "/bin/sh"}, [:binary, args: ["-c", command]])
  end

  defp quote_argument(text), do: "'" <> String.replace(text, "'", "'\\''") <> "'"
end
