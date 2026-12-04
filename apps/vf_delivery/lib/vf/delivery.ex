defmodule Vf.Delivery do
  @moduledoc """
  The delivery of spooled events to the sinks (C05): opening the sinks that the user file declares, the
  flush pass, and the flush kick.

  The layout under the state directory (ARCHITECTURE §7):

    * `spool/`: the event segments (`Vf.Spool`). The flush reads them and never writes them.
    * `sink-state/<key>.json`: one state document per sink (`Vf.Delivery.State`).
    * `sinks/<key>.<kind>.ndjson`: the file that a file sink writes.
    * `flush.lock`: held by a background flush (`Vf.Delivery.Lock`).

  The sink kinds are `otlp` (`Vf.Delivery.OTLPFile`) and `transporter` (`Vf.Delivery.TransporterFile`).
  Both write files, and neither makes a network request in this build. A sink that the user file does not
  declare is not built, and that is not an error.

  The flush kick runs after a record and only requests a flush: it starts `vf flush --background` as a
  detached process (`Vf.Delivery.Kick`). It is never awaited and never fails the run.
  """

  alias Vf.Delivery.{FlushReport, Kick, OTLPFile, Pass, TransporterFile}
  alias Vf.Spool
  alias Vf.Spool.PathEnv

  @background_budget_ms 30_000

  @typedoc "A sink: the module that implements `Vf.Delivery.Sink`, and its state."
  @type sink :: {module(), struct()}
  @type due :: :now | :background
  @type mode :: :normal | :retry_now
  @type sink_error :: {:unsupported, String.t()}
  @type delivery_error :: {atom(), term()}

  @doc "The path environment of `env`, which names the state directory. An empty variable is unset."
  @spec path_env(%{String.t() => String.t()}) :: PathEnv.t()
  def path_env(env) do
    %PathEnv{
      vf_state_dir: setting(env, "VF_STATE_DIR"),
      xdg_state_home: setting(env, "XDG_STATE_HOME"),
      local_app_data: setting(env, "LOCALAPPDATA"),
      home: setting(env, "HOME")
    }
  end

  @doc "The state directory of `env`. Without a state variable there is none, and the error names them."
  @spec state_dir(%{String.t() => String.t()}) ::
          {:ok, Path.t()} | {:error, {:unavailable, String.t()}}
  def state_dir(env) do
    case PathEnv.fetch_state_dir(path_env(env), os()) do
      {:ok, dir} ->
        {:ok, dir}

      :error ->
        {:error, {:unavailable, "no state directory: set VF_STATE_DIR, XDG_STATE_HOME or HOME"}}
    end
  end

  @doc """
  Builds the sink of a declaration, as `Vf.Config.Sinks` reads it (`%{key, kind, raw}`). A file sink
  writes to `sinks/<key>.<kind>.ndjson` under `state_dir`. A kind this build does not build is an error.
  """
  @spec open(map(), Path.t()) :: {:ok, sink()} | {:error, sink_error()}
  def open(%{key: key, kind: "otlp"}, state_dir) do
    {:ok, {OTLPFile, %OTLPFile{key: key, path: sink_file(state_dir, key, "otlp")}}}
  end

  def open(%{key: key, kind: "transporter"}, state_dir) do
    {:ok,
     {TransporterFile, %TransporterFile{key: key, path: sink_file(state_dir, key, "transporter")}}}
  end

  def open(%{kind: kind}, _state_dir), do: {:error, {:unsupported, kind}}

  @doc """
  One flush pass: the events of `spool`, in order, to each sink, from where each sink's cursor is.

  `:now` has no budget. `:background` has a budget of 30 seconds, and a pass that runs out of it stops
  and reports `stopped`. `:retry_now` mode clears the breakers first. The report counts the events each
  sink settled (`delivered`) and the events of a refused batch (`failed`).
  """
  @spec flush(Spool.t(), [sink()], due(), mode()) ::
          {:ok, FlushReport.t()} | {:error, delivery_error()}
  def flush(%Spool{} = spool, sinks, due, mode) do
    Pass.run(spool, sinks, mode, budget(due))
  end

  @doc """
  The flush kick, called after a successful record. It starts `vf flush --background` detached when
  events are pending for a declared sink, no flush holds the lock, and `VF_NO_FLUSH` is not `1`. It
  returns `:ok` in every case, and it never waits for the flush.
  """
  @spec flush_kick(%{String.t() => String.t()}) :: :ok
  def flush_kick(env), do: Kick.run(env)

  defp budget(:now), do: :infinity
  defp budget(:background), do: @background_budget_ms

  defp sink_file(state_dir, key, kind) do
    Path.join([state_dir, "sinks", "#{key}.#{kind}.ndjson"])
  end

  defp setting(env, name) do
    case Map.get(env, name) do
      "" -> nil
      value -> value
    end
  end

  defp os do
    if match?({:win32, _}, :os.type()), do: :windows, else: :unix
  end
end
