defmodule Vf.Pipeline.Record do
  @moduledoc """
  The record step of a run (C06, step 5): the events of the run, as envelopes, written as one batch
  frame with one call to the spool (ADR-E03, NFR-E8).

  The batch order is the trace, the kind events the action emitted, the `waka` events, and the
  `command` event last (I1). A state-changing action writes all of them. A read-only action writes its
  trace alone. A policy write writes no trace (D2). An action that needs no repository and changes
  nothing writes nothing (I3).
  """

  alias Vf.Config
  alias Vf.Pipeline.{Repo, Sanitise}
  alias Vf.Schema
  alias Vf.Schema.{Envelope, Kinds, UUID}

  # A policy write has a nil mutation, so its name is the only mark it carries.
  @policy_writes ["policy"]

  @doc """
  Writes the events of `run` to `spool`, which is `{module, handle}` or `nil`.

  Returns `:skipped` when the run has nothing to record, `:ok` when the batch is written, and
  `{:error, reason}` when the spool refuses it. A run without a spool is refused with `:no_spool`.
  """
  @spec write(map(), {module(), term()} | nil) :: :skipped | :ok | {:error, term()}
  def write(run, spool) do
    case batch(run) do
      [] -> :skipped
      events -> deliver(spool, events)
    end
  end

  defp batch(run) do
    {command?, trace?} = plan(run)
    trace = if trace?, do: [trace_event(run)], else: []
    events = if command?, do: with_command(run, trace), else: trace

    events
    |> Enum.with_index()
    |> Enum.map(fn {event, seq} -> %{event | seq: seq} end)
  end

  # A state-changing action writes a command event. Its trace comes unless it is a policy write.
  # Otherwise a read-only action writes a trace alone, and nothing is written when the action needs
  # no repository or is a policy write.
  defp plan(%{mutation: mutation, name: name}) when mutation != nil do
    {true, name not in @policy_writes}
  end

  defp plan(%{name: name, needs: needs}) do
    {false, name not in @policy_writes and needs != :no_repo}
  end

  defp with_command(run, trace) do
    run = Map.put(run, :git, git_fields(run))
    command = command_event(run)
    trace ++ emitted_events(run) ++ waka_events(run, command) ++ [command]
  end

  defp deliver({module, handle}, events), do: module.write_batch(handle, events)
  defp deliver(nil, _events), do: {:error, :no_spool}

  # The trace carries no repository, branch, worktree or human (I3). Its actor is the run's actor
  # without the human.
  defp trace_event(run) do
    event = envelope(run, UUID.v7(), {:trace, run.trace})
    %{event | actor: %{event.actor | human: nil}}
  end

  defp command_event(run) do
    payload = %Kinds.Command{
      command: command_argv(run),
      result: run.result,
      exit_code: run.code,
      duration_ms: run.trace.duration_ms
    }

    event(run, run.event_id, {:command, payload})
  end

  defp emitted_events(run) do
    Enum.map(run.emitted, fn %{kind: kind, payload: payload} ->
      event(run, UUID.v7(), {kind, flow_payload(payload, run)})
    end)
  end

  defp waka_events(run, command) do
    if waka_enabled?(run.policy) do
      command |> run.waka.(run.policy) |> Enum.map(&event(run, UUID.v7(), {:waka, &1}))
    else
      []
    end
  end

  # The run fills the command, the exit code and the result of a flow event, because the action
  # cannot know them when it emits the event.
  defp flow_payload(%Kinds.Flow{} = flow, run) do
    %{
      flow
      | command: Enum.join(command_argv(run), " "),
        exit_code: run.code,
        result: flow_result(run.result)
    }
  end

  defp flow_payload(payload, _run), do: payload

  defp flow_result(result) when result in [:pass, :override], do: :pass
  defp flow_result(:stopped), do: :stopped
  defp flow_result(_result), do: :error

  defp command_argv(run) do
    ["vf" | Sanitise.sanitise(run.argv, send_file_paths(run.policy))]
  end

  defp waka_enabled?(policy), do: Config.value(policy, "waka.enabled") == {:bool, true}

  defp send_file_paths(policy) do
    case Config.value(policy, "privacy.send_file_paths") do
      {:str, value} -> value
      nil -> "relative"
    end
  end

  defp git_fields(%{repo: nil}), do: %{repo: nil, branch: nil, worktree: nil, backend: nil}

  defp git_fields(%{repo: repo, policy: policy, name: name}) do
    %{
      repo: Repo.id(repo),
      branch: Repo.branch(repo),
      worktree: Path.basename(repo.root),
      backend: Config.git_backend(policy, name)
    }
  end

  # The git fields of a command, emitted or waka event come from the run; the trace has none.
  defp event(run, id, kind_payload) do
    Map.merge(envelope(run, id, kind_payload), run.git)
  end

  defp envelope(run, id, {kind, payload}) do
    now = DateTime.utc_now()

    %Envelope{
      v: Schema.schema_version(),
      id: id,
      ts: now,
      recorded_at: now,
      seq: 0,
      kind: kind,
      machine: run.machine,
      actor: run.actor,
      repo: nil,
      branch: nil,
      branch_instance: nil,
      worktree: nil,
      vf_version: run.vf_version,
      backend: nil,
      data: {kind, payload}
    }
  end
end
