defmodule Vf.Composite.Run do
  @moduledoc """
  The step engine of the composite verbs (C12). A run is a plan of steps (`Vf.Composite.Plan`). Each step
  is done in order, and the state of the run is written after each one, so a step that is done is never
  done again (I1). The steps are:

    * `fetch`: fetches `origin`.
    * `merge_ff`: brings the checked-out branch up to `origin`'s copy of it when origin is ahead, with a
      fast-forward merge in the run's worktree (`Vf.Composite.Git.merge_ff/3`). A branch with commits that
      origin lacks is refused, and a branch that origin does not have is left as it is.
    * `fast_forward`: moves a branch to a source ref when the source is ahead of it. A branch checked out in
      the run's worktree moves by a fast-forward merge there. A branch checked out in another worktree is
      refused, and a diverged branch is refused.
    * `rebase`: rebases the run's branch onto its base in the worktree that holds it. A conflict stops
      the run, with exit 3 (`{:stop, ...}`), and the state says what to continue with.
    * `retest`: runs the quality steps of `vf test` in the worktree that the rebase moved
      (`Vf.Composite.Retest`). A failing step stops the run with exit 3. The retest is done only when it
      passes, so `--continue` runs it again.
    * `remap`: copies the attestations of the rebased commits onto their new commits (`Vf.Composite.Remap`).

  A stop keeps the state, and `--continue` resumes at the step that stopped. A failed step undoes the
  branch moves the run made before it, and removes the state, so the run changes nothing (I5). `--abort`
  undoes a stopped rebase, and then the branch moves. A rebase that finished is put back by abort only when
  a retest stopped the run: the retest comes before the remap, so nothing was written for the rebase yet,
  and the branch goes back to the commit it had, if it is still at the commit the retest tested. Once the
  remap has run, abort refuses the rebase, since git has no undo for a finished rebase, and the remap is
  finished with `--continue`.

  The verbs call `preflight/2` and `act/2`. A new run is refused while another run is in progress, and a
  continue or an abort needs a run in progress. A state that does not decode is refused by `Vf.Composite.State`.
  """

  alias Vf.Composite.{Git, Remap, Retest, State}
  alias Vf.Flow.{FlowConfig, FlowError}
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

      finish(drive(cx, state, []))
    end
  end

  defp continue(%Cx{repo: repo} = cx, command) do
    with {:ok, state} <- present(repo, command) do
      state = %{state | resumes: state.resumes + 1}
      finish(drive(cx, state, []))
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

  # An abort puts a rebase in progress back. A rebase that finished is put back only when a retest stopped
  # the run, since the retest comes before the remap, and nothing was written for the rebase yet.
  defp undo_rebase(repo, %State{path: path, rebase: rebase} = state) do
    case Git.rebasing?(repo, path) do
      {:ok, true} -> Git.rebase_abort(repo, path)
      {:ok, false} when rebase == nil -> :ok
      {:ok, false} -> rewind(repo, state)
      {:error, _reason} = error -> error
    end
  end

  # A retest that stopped the run leaves the rebase finished. The branch goes back to the commit it had, when
  # it is still at the tip that the retest tested: a commit made since would be dropped by the reset.
  defp rewind(repo, %State{status: {:stopped, :retest, _}, rebase: %{head: head}} = state) do
    with {:ok, tip} <- Git.require_branch(repo, state.branch),
         :ok <- tested(state, tip),
         do: Git.reset_keep(repo, state.path, head)
  end

  defp rewind(_repo, state), do: {:error, FlowError.refused(finished_message(state.command))}

  defp tested(%State{tip: tip}, tip), do: :ok

  defp tested(state, _tip),
    do:
      {:error,
       FlowError.refused(
         "#{state.branch} has moved since the retest stopped the run, and abort would drop the commits made since: run vf #{state.command} --continue, or move the branch back to the commit the retest tested"
       )}

  defp finished_message(command),
    do:
      "the rebase finished, so abort cannot undo it: run vf #{command} --continue to finish the remap"

  defp undo_moves(repo, %State{} = state) do
    state.moved
    |> Enum.reverse()
    |> Enum.reduce_while(:ok, fn move, :ok ->
      case undo_move(repo, state, move) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # A branch that this run's worktree has checked out is put back by a reset in that worktree, so its files
  # go back with it. Any other branch is moved back as a ref.
  defp undo_move(repo, state, %{ref: ref, before: before, after: new}) do
    branch = String.replace_prefix(ref, "refs/heads/", "")

    with {:ok, path} <- Git.checked_out_at(repo, branch) do
      if path == state.path,
        do: Git.reset_keep(repo, path, before),
        else: Git.move(repo, ref, before, new, Reflog.message(state.command, state.id))
    end
  end

  # Runs the steps from the state's `next`, and returns how the run ended, with the context that holds
  # what the steps said. A step that is done is written before the next one starts. A stop is written
  # too. A failed step is undone.
  defp drive(cx, %State{} = state, refs) do
    case Enum.at(state.steps, state.next) do
      nil ->
        {:done, cx, state, refs}

      {:merge_ff, _branch, _source} = step ->
        merge_ff(cx, state, refs, step)

      {:retest} ->
        retest(cx, state, refs)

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

  # A failing retest stops the run as a conflict does, with exit 3. The retest is done only when it
  # passes, so the state's `next` stays on it, and `--continue` runs it again.
  defp retest(cx, state, refs) do
    case Retest.run(cx, state.path) do
      {:ok, cx} ->
        advance(cx, %{state | next: state.next + 1, status: :running}, refs)

      {:stopped, cx, detail} ->
        with {:ok, tip} <- Git.require_branch(cx.repo, state.branch) do
          state = %{state | status: {:stopped, :retest, continue_with(state)}, tip: tip}
          stop(cx, state, refs, :retest, detail)
        end
    end
  end

  # The checked-out branch of a sync, a topic or a base, is brought up to origin's copy of it before the base
  # steps and the rebase, so the rebase is on the updated tip. A refusal undoes the run, as a failed step does.
  defp merge_ff(cx, state, refs, {:merge_ff, branch, source}) do
    case bring_up(cx, state, branch, source) do
      {:ok, cx, state, step_refs} ->
        state = %{state | next: state.next + 1, status: :running}
        advance(cx, state, refs ++ step_refs)

      {:error, _reason} = error ->
        _undone = rollback(cx, state)
        error
    end
  end

  defp bring_up(%Cx{repo: repo} = cx, state, branch, source) do
    with {:ok, local} <- Git.require_branch(repo, branch),
         {:ok, remote} <- Git.ref_oid(repo, source) do
      compare(cx, state, branch, source, local, remote)
    end
  end

  defp compare(cx, state, branch, _source, _local, nil),
    do:
      {:ok, Cx.say(cx, "#{branch}: not pushed, so there is nothing to fast-forward\n"), state, []}

  defp compare(cx, state, branch, _source, local, local),
    do: {:ok, Cx.say(cx, "#{branch}: up to date with origin/#{branch}\n"), state, []}

  defp compare(%Cx{repo: repo} = cx, state, branch, source, local, remote) do
    with {:ok, behind?} <- Git.ancestor?(repo, local, remote),
         {:ok, ahead?} <- Git.ancestor?(repo, remote, local) do
      cond do
        behind? ->
          fast_forward_checked_out(cx, state, branch, source, local, remote)

        ahead? ->
          {:ok,
           Cx.say(cx, "#{branch}: ahead of origin/#{branch}, so there is nothing to apply\n"),
           state, []}

        true ->
          {:error, diverged(branch)}
      end
    end
  end

  defp fast_forward_checked_out(cx, state, branch, source, local, remote) do
    with {:ok, state, refs} <- move_forward(cx, state, branch, source, local, remote) do
      {:ok, Cx.say(cx, "#{branch}: fast-forwarded to origin/#{branch}\n"), state, refs}
    end
  end

  # A base is moved only by a fast-forward, so its own commits are reconciled by vf update. A topic that has
  # diverged is left as it is, since sync moves a branch only by fast-forward.
  defp diverged(branch) do
    if branch in [FlowConfig.branch_name(:master), FlowConfig.branch_name(:dev)],
      do:
        FlowError.refused(
          "#{branch} has commits that origin does not have, and only a fast-forward moves #{branch}: run vf update on #{branch} first"
        ),
      else:
        FlowError.refused(
          "#{branch} has diverged from origin/#{branch}: sync only fast-forwards a branch, so nothing was changed"
        )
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
      :ok -> {:stopped, cx, state, refs, at, detail}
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
        local_behind? -> move_forward(cx, state, branch, source, local, remote)
        true -> {:error, refused_forward(branch, source)}
      end
    end
  end

  defp refused_forward(branch, source),
    do:
      FlowError.refused(
        "#{branch} cannot fast-forward to #{source}: rule: only a fast-forward moves #{branch}"
      )

  defp move_forward(%Cx{} = cx, state, branch, source, local, remote) do
    ref = "refs/heads/" <> branch

    with :ok <- move_ref(cx, state, branch, source, local, remote) do
      move = %{ref: ref, before: local, after: remote}
      {:ok, %{state | moved: state.moved ++ [move]}, [%{name: ref, old: local, new: remote}]}
    end
  end

  # A branch that this run's worktree has checked out moves by a fast-forward merge in that worktree, so its
  # files move with it. A branch that another worktree has checked out cannot move under it. Any other
  # branch moves as a ref.
  defp move_ref(%Cx{repo: repo} = cx, state, branch, source, local, remote) do
    with {:ok, path} <- Git.checked_out_at(repo, branch) do
      cond do
        path == nil ->
          Git.move(
            repo,
            "refs/heads/" <> branch,
            remote,
            local,
            Reflog.message(state.command, cx.event_id)
          )

        path == state.path ->
          Git.merge_ff(repo, path, source)

        true ->
          {:error,
           FlowError.refused("#{branch} is checked out at #{path}: check it out elsewhere first")}
      end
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

  defp finish({:done, cx, state, refs}) do
    with :ok <- State.delete(cx.repo) do
      {:ok, :pass, cx |> emit(state, refs) |> Cx.say("#{state.command}: done\n")}
    end
  end

  defp finish({:stopped, cx, state, refs, at, detail}) do
    {:ok, :stopped, cx |> emit(state, refs) |> Cx.say(stop_message(state.command, at, detail))}
  end

  defp finish({:error, _reason} = error), do: error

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
