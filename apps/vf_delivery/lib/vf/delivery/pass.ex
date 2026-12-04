defmodule Vf.Delivery.Pass do
  @moduledoc """
  The flush pass (C05): the events of the spool, in order, to each sink, one window at a time.

  A sink has a cursor, the number of spool events it has settled. A window is the next events from
  the cursor, at most 25, and it goes to the sink in one `send/2`. A window the sink accepts is settled
  and the cursor moves past it. A window the sink refuses stays pending, the pass stops for that sink,
  and the next sink is tried (I1). The cursor is in the sink's state document, so a later pass sends
  only what is not yet settled, and no event is ever removed from the spool (I5).

  While its pass runs, a sink is claimed (I3): the state document holds `claimed_by` and `lease_until`.
  A pass that finds a live claim of another flusher skips that sink. The claim is released when the pass
  ends, even when the send raised, so the next pass sends the same window again (I4, D-4).

  A sink whose breaker is open is skipped, unless the pass is a retry, which clears the breaker. The
  budget, when there is one, is checked before each window: a pass that runs out of it stops and reports
  `stopped`.
  """

  alias Vf.Delivery.{Breaker, FlushReport, State}
  alias Vf.Schema.UUID
  alias Vf.Spool

  @window 25
  @lease_seconds 30

  @doc """
  Runs one pass over `sinks` with the events of `spool`. `mode` is `:normal` or `:retry_now`, and
  `budget_ms` is the budget in milliseconds, or `:infinity`. Returns the report, or an error when the spool
  cannot be read or a state document cannot be written.
  """
  @spec run(
          Spool.t(),
          [{module(), struct()}],
          :normal | :retry_now,
          non_neg_integer() | :infinity
        ) ::
          {:ok, FlushReport.t()} | {:error, term()}
  def run(%Spool{dir: dir} = spool, sinks, mode, budget_ms) do
    case Spool.read_events(spool) do
      {:ok, events} ->
        ctx = %{
          state_dir: Path.dirname(dir),
          events: events,
          total: length(events),
          mode: mode,
          owner: UUID.v7(),
          now: System.system_time(:second),
          deadline: deadline(budget_ms)
        }

        Enum.reduce_while(sinks, {:ok, %FlushReport{}}, &sink_step(&1, &2, ctx))

      {:error, reason} ->
        {:error, {:spool, reason}}
    end
  end

  defp sink_step({module, sink}, {:ok, report}, ctx) do
    case deliver(module, sink, ctx) do
      {:ok, sink_report, :continue} -> {:cont, {:ok, merge(report, sink_report)}}
      {:ok, sink_report, :budget} -> {:halt, {:ok, merge(report, sink_report)}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  defp deliver(module, sink, ctx) do
    state = State.read(ctx.state_dir, module.key(sink))

    cond do
      state.cursor >= ctx.total -> idle()
      claimed_by_other?(state, ctx) -> idle()
      breaker_open?(state, ctx) -> idle()
      true -> claim(module, sink, state, ctx)
    end
  end

  defp idle, do: {:ok, %FlushReport{}, :continue}

  defp claimed_by_other?(state, ctx) do
    state.claimed_by not in [nil, ctx.owner] and (state.lease_until || 0) > ctx.now
  end

  defp breaker_open?(state, ctx) do
    ctx.mode == :normal and (state.breaker_until || 0) > ctx.now
  end

  # The claim is written before the first send, and it is released after the last window, on every exit.
  defp claim(module, sink, state, ctx) do
    claimed = %{
      state
      | claimed_by: ctx.owner,
        lease_until: lease(),
        breaker_until: if(ctx.mode == :retry_now, do: nil, else: state.breaker_until)
    }

    with :ok <- State.write(ctx.state_dir, claimed) do
      try do
        windows(module, sink, claimed, ctx, %FlushReport{})
      after
        release(ctx.state_dir, claimed.key)
      end
    end
  end

  defp release(state_dir, key) do
    state = State.read(state_dir, key)
    _ = State.write(state_dir, %{state | claimed_by: nil, lease_until: nil})
    :ok
  end

  defp windows(module, sink, state, ctx, acc) do
    batch = Enum.slice(ctx.events, state.cursor, @window)

    cond do
      batch == [] -> {:ok, acc, :continue}
      over_budget?(ctx) -> {:ok, %{acc | stopped: true}, :budget}
      true -> send_window(module, sink, state, batch, ctx, acc)
    end
  end

  defp send_window(module, sink, state, batch, ctx, acc) do
    case module.send(sink, batch) do
      :ok -> settle_delivered(module, sink, state, batch, ctx, acc)
      {:error, _reason} -> settle_refused(state, batch, ctx, acc)
    end
  end

  defp settle_delivered(module, sink, state, batch, ctx, acc) do
    settled = %{
      state
      | cursor: state.cursor + length(batch),
        failures: 0,
        breaker_until: nil,
        lease_until: lease()
    }

    with :ok <- State.write(ctx.state_dir, settled) do
      windows(module, sink, settled, ctx, %{acc | delivered: acc.delivered + length(batch)})
    end
  end

  # A refusal counts one failure, and the fifth in a row opens the breaker. The pass stops for this
  # sink, and the batch stays pending.
  defp settle_refused(state, batch, ctx, acc) do
    failures = state.failures + 1
    open = Breaker.open_seconds(failures)

    refused = %{
      state
      | failures: failures,
        breaker_until: if(open > 0, do: ctx.now + open),
        lease_until: lease()
    }

    with :ok <- State.write(ctx.state_dir, refused) do
      {:ok, %{acc | failed: acc.failed + length(batch), stopped: true}, :continue}
    end
  end

  defp merge(report, sink_report) do
    %{
      report
      | delivered: report.delivered + sink_report.delivered,
        failed: report.failed + sink_report.failed,
        stopped: report.stopped or sink_report.stopped
    }
  end

  defp lease, do: System.system_time(:second) + @lease_seconds

  defp deadline(:infinity), do: :infinity
  defp deadline(budget_ms), do: System.monotonic_time(:millisecond) + budget_ms

  defp over_budget?(%{deadline: :infinity}), do: false
  defp over_budget?(%{deadline: deadline}), do: System.monotonic_time(:millisecond) >= deadline
end
