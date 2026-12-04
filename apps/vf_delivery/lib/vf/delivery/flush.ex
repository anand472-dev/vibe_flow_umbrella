defmodule Vf.Delivery.Flush do
  @moduledoc """
  `vf flush` (C05): one delivery pass over the spool, to the sinks that the user file declares.

  It is a pipeline action with no mutation (`mutation/0` is nil), so the run records no event. A flush that
  recorded events would never drain its own spool. What it writes is the sink state, one document per sink
  (`Vf.Delivery.State`), and that is where each sink's delivery is settled. It prints one summary line.

  `--background` is the form that the flush kick starts. It takes the flush lock, so one background flush
  runs at a time, and it has the background budget. `--retry-now` clears the breakers first.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Delivery
  alias Vf.Delivery.{FlushReport, Lock}
  alias Vf.Pipeline.Cx
  alias Vf.Spool

  @usage "usage: flush [--background] [--retry-now]"

  @impl true
  def name, do: "flush"

  @impl true
  def needs, do: :repo_optional

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(cx), do: {:ok, cx}

  @impl true
  def act(%Cx{argv: [_name | args], env: env} = cx) do
    with {:ok, opts} <- options(args),
         {:ok, state_dir} <- Delivery.state_dir(env) do
      locked(cx, opts, state_dir)
    end
  end

  defp options(args) do
    Enum.reduce_while(args, {:ok, %{background: false, retry_now: false}}, fn
      "--background", {:ok, opts} -> {:cont, {:ok, %{opts | background: true}}}
      "--retry-now", {:ok, opts} -> {:cont, {:ok, %{opts | retry_now: true}}}
      _other, _acc -> {:halt, {:error, {:usage, @usage}}}
    end)
  end

  defp locked(cx, %{background: false} = opts, state_dir), do: flush(cx, opts, state_dir)

  defp locked(cx, %{background: true} = opts, state_dir) do
    case Lock.acquire(state_dir) do
      :ok ->
        try do
          flush(cx, opts, state_dir)
        after
          Lock.release(state_dir)
        end

      :held ->
        {:ok, :pass, cx}

      {:error, reason} ->
        {:error, {:unavailable, "cannot take the flush lock: #{inspect(reason)}"}}
    end
  end

  defp flush(%Cx{env: env} = cx, opts, state_dir) do
    case Config.sinks(Config.user_file(env)) do
      {:ok, load} -> deliver(cx, opts, sinks(load, state_dir))
      {:error, reason} -> {:error, {:unavailable, "sinks: #{inspect(reason)}"}}
    end
  end

  # Vf.Config.Sinks loads only the kinds that Vf.Delivery.open/2 builds, so every declaration opens.
  defp sinks(load, state_dir) do
    for entry <- load.sinks, {:ok, sink} <- [Delivery.open(entry, state_dir)], do: sink
  end

  defp deliver(cx, _opts, []) do
    {:ok, :pass, Cx.say(cx, "no delivery sinks are configured\n")}
  end

  defp deliver(%Cx{env: env} = cx, opts, sinks) do
    case run_pass(env, sinks, opts) do
      {:ok, report} -> {:ok, :pass, Cx.say(cx, summary(report))}
      {:error, reason} -> {:error, {:unavailable, "cannot flush: #{inspect(reason)}"}}
    end
  end

  defp run_pass(env, sinks, opts) do
    case Spool.open_spool_read_only(Delivery.path_env(env)) do
      {:ok, nil} -> {:ok, %FlushReport{}}
      {:ok, spool} -> Delivery.flush(spool, sinks, due(opts), mode(opts))
      {:error, reason} -> {:error, {:spool, reason}}
    end
  end

  defp due(%{background: true}), do: :background
  defp due(_opts), do: :now

  defp mode(%{retry_now: true}), do: :retry_now
  defp mode(_opts), do: :normal

  defp summary(%FlushReport{delivered: delivered, failed: failed, stopped: stopped}) do
    suffix = if stopped, do: ", stopped", else: ""
    "flush: delivered #{delivered}, failed #{failed}#{suffix}\n"
  end
end
