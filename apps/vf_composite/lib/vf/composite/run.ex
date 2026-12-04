defmodule Vf.Composite.Run do
  @moduledoc """
  The step engine of the composite verbs (C12). A run is a plan of steps (`Vf.Composite.Plan`). Each step
  is done in order, and the state of the run is written after each one, so a step that is done is never
  done again (I1). The steps are:

    * `fetch`: fetches `origin`.
    * `fast_forward`: moves a branch to a source ref when the source is ahead of it. The move is a ref
      transaction, so a branch checked out in a worktree is refused, and a diverged branch is refused.
    * `rebase`: rebases the run's branch onto its base in the worktree that holds it. A conflict stops
      the run, with exit 3 (`{:stop, ...}`), and the state says what to continue with.
    * `remap`: copies the attestations of the rebased commits onto their new commits (`Vf.Composite.Remap`).

  A stop keeps the state, and `--continue` resumes at the step that stopped. A failed step undoes the
  branch moves the run made before it, and removes the state, so the run changes nothing (I5). `--abort`
  undoes a stopped rebase, and then the branch moves. A rebase that finished cannot be undone by abort,
  since git's rebase has no undo once it has finished, so abort refuses it and the remap is finished
  with `--continue`.

  The verbs call `preflight/2` and `act/2`. A new run is refused while another run is in progress, and a
  continue or an abort needs a run in progress. A state that does not decode is refused by `Vf.Composite.State`.
  """

  alias Vf.Composite.{Git, Remap, State}
  alias Vf.Flow.FlowError
  alias Vf.Pipeline.{Cx, Emit, Reflog}

  @typedoc "The plan of a verb: the branch it rebases (or `nil`) and its steps, for the repository and policy."
  @type plan :: (Vf.Pipeline.Repo.t(), Vf.Config.Policy.t() -> Vf.Composite.Plan.t())

  @conflict "a conflict"

  @doc """
  Checks a verb's run before anything moves. A new run needs no run in progress and a plan that holds.
  `--continue` and `--abort` need a run in progress, and a rebase that stopped needs its rebase still
  in progress.
  """
  @spec preflight(Cx.t(), plan()) :: {:ok, Cx.t()} | {:error, FlowError.t()}
  def preflight(%Cx{argv: [command | args]} = cx, plan) do
    with {:ok, mode} <- mode(command, args) do
      case mode do
        :run -> preflight_run(cx, plan)
        _continue_or_abort -> preflight_resume(cx, command, mode)
      end
    end
  end

  @doc "Runs a verb: starts a new run, or continues or aborts the run in progress."
  @spec act(Cx.t(), plan()) :: {:ok, :pass | :stopped, Cx.t()} | {:error, FlowError.t()}
  def act(%Cx{argv: [command | args]} = cx, plan) do
    with {:ok, mode} <- mode(command, args) do
      case mode do
        :run -> start(cx, command, plan)
        :continue -> continue(cx, command)
        :abort -> abort(cx, command)
      end
    end
  end

  defp mode(_command, []), do: {:ok, :run}
  defp mode(_command, ["--continue"]), do: {:ok, :continue}
  defp mode(_command, ["--abort"]), do: {:ok, :abort}

  defp mode(command, _args),
    do: {:error, FlowError.usage("#{command} takes no argument, or --continue or --abort")}

  defp preflight_run(%Cx{repo: repo} = cx, plan) do
    with {:ok, state} <- State.read(repo),
         :ok <- idle(state),
         {:ok, _branch, _steps} <- plan.(repo, cx.policy) do
      {:ok, cx}
    end
  end

  defp idle(nil), do: :ok

  defp idle(%State{command: running}),
    do:
      {:error,
       FlowError.refused(
         "a run of #{running} is in progress: continue it with vf #{running} --continue, or undo it with vf #{running} --abort"
       )}

  defp preflight_resume(%Cx{repo: repo} = cx, command, mode) do
    with {:ok, state} <- present(repo, command),
         :ok <- continuable(repo, state, mode) do
      {:ok, cx}
    end
  end

  # A rebase that stopped can only go on while git still has it in progress.
  defp continuable(_repo, _state, :abort), do: :ok

  defp continuable(repo, %State{status: {:stopped, :rebase, _}, path: path} = state, :continue) do
    case Git.rebasing?(repo, path) do
      {:ok, true} ->
        :ok

      {:ok, false} ->
        {:error,
         FlowError.refused(
           "the rebase is no longer in progress: run vf #{state.command} --abort to undo the run"
         )}

      {:error, _reason} = error ->
        error
    end
  end

  defp continuable(_repo, _state, :continue), do: :ok

  defp present(repo, command) do
    case State.read(repo) do
      {:ok, nil} ->
        {:error,
         FlowError.refused(
           "no #{command} run is in progress: there is nothing to continue or abort"
         )}

      other ->
        other
    end
  end

  defp start(%Cx{repo: repo} = cx, command, plan) do
    with {:ok, branch, steps} <- plan.(repo, cx.policy) do
      state = %State{
        id: cx.event_id,
        command: command,
        path: repo.root,
        branch: branch,
        steps: steps
      }

      finish(drive(cx, state, []), cx)
    end
  end

  defp continue(%Cx{repo: repo} = cx, command) do
    with {:ok, state} <- present(repo, command) do
      state = %{state | resumes: state.resumes + 1}
      finish(drive(cx, state, []), cx)
    end
  end

  defp abort(%Cx{repo: repo} = cx, command) do
    with {:ok, state} <- present(repo, command),
         :ok <- undo_rebase(repo, state),
         :ok <- undo_moves(repo, state),
         :ok <- State.delete(repo) do
      {:ok, :pass, Cx.say(cx, "#{command}: aborted\n")}
    end
  end

  # An abort puts a rebase in progress back. A rebase that finished is not undone: it has no undo.
  defp undo_rebase(repo, %State{path: path, rebase: rebase} = state) do
    case Git.rebasing?(repo, path) do
      {:ok, true} -> Git.rebase_abort(repo, path)
      {:ok, false} when rebase == nil -> :ok
      {:ok, false} -> {:error, FlowError.refused(finished_message(state.command))}
      {:error, _reason} = error -> error
    end
  end

  defp finished_message(command),
    do:
      "the rebase finished, so abort cannot undo it: run vf #{command} --continue to finish the remap"

  defp undo_moves(repo, %State{} = state) do
    state.moved
    |> Enum.reverse()
    |> Enum.reduce_while(:ok, fn move, :ok ->
      message = Reflog.message(state.command, state.id)

      case Git.move(repo, move.ref, move.before, move.after, message) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # Runs the steps from the state's `next`, and returns how the run ended. A step that is done is
  # written before the next one starts. A stop is written too. A failed step is undone.
  defp drive(cx, %State{} = state, refs) do
    case Enum.at(state.steps, state.next) do
      nil ->
        {:done, state, refs}

      step ->
        case run_step(cx, state, step) do
          {:ok, state, step_refs} ->
            state = %{state | next: state.next + 1, status: :running}
            advance(cx, state, refs ++ step_refs)

          {:stop, state, at, step_refs, detail} ->
            state = %{state | status: {:stopped, at, continue_with(state)}}
            stop(cx, state, refs ++ step_refs, at, detail)

          {:error, _reason} = error ->
            _undone = rollback(cx, state)
            error
        end
    end
  end

  # A state that cannot be written stops the run with the error. The state last written stays, so a
  # step that was done is repeated by `--continue`, and the steps are written to repeat safely.
  defp advance(cx, state, refs) do
    case State.write(cx.repo, state) do
      :ok -> drive(cx, state, refs)
      {:error, _reason} = error -> error
    end
  end

  defp stop(cx, state, refs, at, detail) do
    case State.write(cx.repo, state) do
      :ok -> {:stopped, state, refs, at, detail}
      {:error, _reason} = error -> error
    end
  end

  defp rollback(cx, %State{} = state) do
    _undone = undo_moves(cx.repo, state)
    State.delete(cx.repo)
  end

  defp continue_with(%State{command: command}), do: "vf #{command} --continue"

  defp run_step(cx, state, {:fetch}) do
    with :ok <- Git.fetch(cx.repo, "origin"), do: {:ok, state, []}
  end

  defp run_step(cx, state, {:fast_forward, branch, source}) do
    with {:ok, local} <- Git.branch_tip(cx.repo, branch),
         {:ok, remote} <- Git.ref_oid(cx.repo, source) do
      catch_up(cx, state, branch, source, local, remote)
    end
  end

  defp run_step(cx, %State{status: {:stopped, :rebase, _}} = state, {:rebase, _base}),
    do: continue_rebase(cx, state)

  defp run_step(cx, state, {:rebase, base}), do: start_rebase(cx, state, base)

  defp run_step(cx, state, {:remap}), do: remap(cx, state)

  defp catch_up(_cx, state, _branch, _source, nil, _remote), do: {:ok, state, []}
  defp catch_up(_cx, state, _branch, _source, _local, nil), do: {:ok, state, []}

  defp catch_up(%Cx{repo: repo} = cx, state, branch, source, local, remote) do
    with {:ok, local_behind?} <- Git.ancestor?(repo, local, remote),
         {:ok, ahead?} <- Git.ancestor?(repo, remote, local) do
      cond do
        ahead? -> {:ok, state, []}
        local_behind? -> move_forward(cx, state, branch, local, remote)
        true -> {:error, refused_forward(branch, source)}
      end
    end
  end

  defp refused_forward(branch, source),
    do:
      FlowError.refused(
        "#{branch} cannot fast-forward to #{source}: rule: only a fast-forward moves #{branch}"
      )

  defp move_forward(%Cx{repo: repo} = cx, state, branch, local, remote) do
    ref = "refs/heads/" <> branch

    with :ok <- free(repo, branch),
         :ok <- Git.move(repo, ref, remote, local, Reflog.message(state.command, cx.event_id)) do
      move = %{ref: ref, before: local, after: remote}
      {:ok, %{state | moved: state.moved ++ [move]}, [%{name: ref, old: local, new: remote}]}
    end
  end

  # A branch that a worktree has checked out cannot move under it.
  defp free(repo, branch) do
    case Git.checked_out_at(repo, branch) do
      {:ok, nil} ->
        :ok

      {:ok, path} ->
        {:error,
         FlowError.refused("#{branch} is checked out at #{path}: check it out elsewhere first")}

      {:error, _reason} = error ->
        error
    end
  end

  defp start_rebase(%Cx{repo: repo}, state, base) do
    with {:ok, upstream} <- Git.require_branch(repo, base),
         {:ok, head} <- Git.require_branch(repo, state.branch) do
      state = %{state | rebase: %{branch: state.branch, head: head, upstream: upstream}}

      case Git.rebase_start(repo, state.path, upstream) do
        {:ok, :done} -> rebased(repo, state)
        {:ok, :stopped} -> {:stop, state, :rebase, [], @conflict}
        {:error, _reason} = error -> error
      end
    end
  end

  # The rebase is in progress, as `preflight/2` checked, so it goes on.
  defp continue_rebase(%Cx{repo: repo}, state) do
    case Git.rebase_continue(repo, state.path) do
      {:ok, :done} -> rebased(repo, state)
      {:ok, :stopped} -> {:stop, state, :rebase, [], @conflict}
      {:error, _reason} = error -> error
    end
  end

  # The branch that the rebase moved, for the flow event. Nothing is undone for it.
  defp rebased(repo, %State{rebase: %{branch: branch, head: head}} = state) do
    with {:ok, new} <- Git.require_branch(repo, branch) do
      refs = if new == head, do: [], else: [%{name: "refs/heads/" <> branch, old: head, new: new}]
      {:ok, state, refs}
    end
  end

  defp remap(%Cx{repo: repo} = cx, %State{rebase: rebase} = state) do
    case Remap.run(repo, state.command, cx.event_id, rebase) do
      :ok -> {:ok, state, []}
      {:error, {_tag, detail}} -> {:stop, state, :remap, [], detail}
    end
  end

  defp finish({:done, state, refs}, cx) do
    with :ok <- State.delete(cx.repo) do
      {:ok, :pass, cx |> emit(state, refs) |> Cx.say("#{state.command}: done\n")}
    end
  end

  defp finish({:stopped, state, refs, at, detail}, cx) do
    {:ok, :stopped, cx |> emit(state, refs) |> Cx.say(stop_message(state.command, at, detail))}
  end

  defp finish({:error, _reason} = error, _cx), do: error

  defp emit(cx, _state, []), do: cx
  defp emit(cx, %State{command: command}, refs), do: Emit.emit_flow(cx, op(command), refs)

  defp op("rebase"), do: :rebase
  defp op("update"), do: :update
  defp op("sync"), do: :other

  defp stop_message(command, at, detail) do
    "#{command}: stopped at #{at}: #{detail}\n" <>
      "resolve it, then run vf #{command} --continue; vf #{command} --abort undoes the run\n"
  end
end
