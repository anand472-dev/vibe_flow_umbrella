defmodule Vf.Flow.Integrate.Local do
  @moduledoc """
  The local steps of `vf integrate` once the review request is approved (design/vf_interface §9.7,
  steps 5 and 6). The topic is fast-forwarded into its target, the target is pushed, and the topic
  is cleaned up: its remote branch, its worktree, its local branch and its `gitflow.*` keys. Step 7,
  the changelog and the bump record, is not built in this build.

  The refusals come first, and they change nothing. The topic is checked out in the main worktree,
  which cannot be removed. The target does not exist. The target cannot fast-forward to the topic.
  The topic's worktree has changes. Each of these exits 2.

  After them, a git failure stops the run with its message and exits 1, and the steps that completed
  before it stay done (§9.7). A failed fast-forward changes nothing. A failed push leaves the local
  target at the topic, and a second run pushes it and finishes the cleanup.

  The topic's own worktree is the one the run is in, so the steps run from the main worktree, which
  survives the cleanup. Every git call goes through `Vf.Flow.Store`, and so through `Vf.Git.Backend`.
  """

  alias Vf.Flow.{FlowError, Store, Worktree}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  @topic_keys ["base", "vfinstance", "vfstartedat"]

  @typedoc "The topic: the branch that HEAD names, and the branch it integrates into."
  @type topic :: %{branch: String.t(), target: String.t()}

  @doc """
  Integrates the topic at `head` into its target. `repo` is the topic's own worktree. The result is
  `{:ok, :pass, cx}` when every step ran. A step that failed after the refusals is
  `{:ok, {:error, :integrate}, cx}`, with the failure on standard output, and it exits 1. A refusal is
  `{:error, error}`, and it exits 2.
  """
  @spec run(Cx.t(), Repo.t(), topic(), String.t()) ::
          {:ok, Vf.Pipeline.Action.act_outcome(), Cx.t()} | {:error, {atom(), String.t()}}
  def run(%Cx{} = cx, %Repo{} = repo, topic, head) do
    with {:ok, main} <- Store.main_worktree(repo),
         :ok <- not_main(repo.root, main, topic.branch),
         {:ok, base_tip} <- base_tip(repo, topic.target),
         :ok <- fast_forward(repo, base_tip, head, topic),
         :ok <- clean(repo, topic.branch) do
      plan = Map.merge(topic, %{base_tip: base_tip, head: head, topic_root: repo.root})
      land(cx, at(repo, main), plan)
    end
  end

  defp land(cx, main, plan) do
    result =
      with :ok <- move_target(main, plan, cx.event_id),
           :ok <- push(main, plan.target),
           do: cleanup(main, plan, cx.event_id)

    case result do
      :ok ->
        {:ok, :pass, success(cx, main, plan)}

      {:error, {_tag, message}} ->
        {:ok, {:error, :integrate}, Cx.say(%{cx | repo: main}, "vf integrate: #{message}\n")}
    end
  end

  defp success(cx, main, plan) do
    refs = [
      %{name: "refs/heads/" <> plan.target, old: plan.base_tip, new: plan.head},
      %{name: "refs/heads/" <> plan.branch, old: plan.head, new: nil}
    ]

    text = "integrated #{plan.branch} into #{plan.target}: #{plan.target} is at #{plan.head}\n"

    %{cx | repo: main}
    |> Emit.emit_flow(:integrate, refs)
    |> Cx.say(text)
  end

  defp not_main(root, main, branch) when root == main do
    {:error,
     FlowError.refused(
       "#{branch} is checked out in the main worktree: integrate it from its own worktree, " <>
         "since integrate removes that worktree"
     )}
  end

  defp not_main(_root, _main, _branch), do: :ok

  defp base_tip(repo, target) do
    case Store.tip(repo, target) do
      {:ok, nil} -> {:error, FlowError.refused("there is no branch #{target}")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  defp fast_forward(repo, base_tip, head, %{branch: branch, target: target}) do
    case Store.ancestor?(repo, base_tip, head) do
      {:ok, true} ->
        :ok

      {:ok, false} ->
        {:error,
         FlowError.refused(
           "#{target} cannot fast-forward to #{branch}: rule: only a fast-forward moves " <>
             "#{target}, so #{branch} must contain the commit of #{target}"
         )}

      {:error, _reason} = error ->
        error
    end
  end

  defp clean(repo, branch) do
    case Store.run(repo, ["status", "--porcelain"]) do
      {:ok, ""} ->
        :ok

      {:ok, _changes} ->
        {:error,
         FlowError.refused("#{branch} has changes in its worktree: commit or discard them first")}

      {:error, _reason} = error ->
        error
    end
  end

  # The target moves in the worktree that has it checked out, so that worktree follows the merge. A
  # target checked out nowhere moves by a ref transaction, which checks the old commit.
  defp move_target(main, %{target: target} = plan, event_id) do
    with {:ok, worktrees} <- Store.worktrees(main) do
      case worktrees do
        %{^target => path} -> merge_in(main, path, plan.head)
        _free -> move_ref(main, plan, event_id)
      end
    end
  end

  defp merge_in(repo, path, head) do
    with {:ok, _output} <- Store.run_at(repo, path, ["merge", "--ff-only", head]), do: :ok
  end

  defp move_ref(repo, %{target: target, base_tip: base_tip, head: head}, event_id) do
    ops = [{:update, "refs/heads/" <> target, head, base_tip}]
    Store.transact(repo, ops, Reflog.message("integrate", event_id))
  end

  defp push(repo, target) do
    with {:ok, _output} <- Store.run(repo, ["push", "origin", target]), do: :ok
  end

  defp cleanup(main, plan, event_id) do
    with :ok <- delete_remote(main, plan.branch),
         :ok <- Worktree.remove(main, plan.topic_root, false),
         :ok <- delete_local(main, plan, event_id),
         do: unset_keys(main, plan.branch)
  end

  defp delete_remote(repo, branch) do
    with {:ok, _output} <- Store.run(repo, ["push", "origin", "--delete", branch]), do: :ok
  end

  defp delete_local(repo, %{branch: branch, head: head}, event_id) do
    ops = [{:delete, "refs/heads/" <> branch, head}]
    Store.transact(repo, ops, Reflog.message("integrate", event_id))
  end

  defp unset_keys(repo, branch) do
    Enum.reduce_while(@topic_keys, :ok, fn key, :ok ->
      case Store.config_unset(repo, "gitflow.branch.#{branch}.#{key}") do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp at(%Repo{handle: handle} = repo, path) do
    %{repo | root: path, handle: %{handle | path: path}}
  end
end
