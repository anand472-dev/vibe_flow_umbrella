defmodule Vf.Flow.Delete do
  @moduledoc """
  `vf delete <topic>` (C11, FB-9, FB-10). It removes a topic branch, its worktree and its keys. A topic
  that is not merged into its parent is refused, with the number of commits the parent does not have.
  `-f` abandons it. The branch that HEAD names is refused, because it cannot be removed while checked out.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, Store, TopicType, Worktree}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  @topic_keys ["base", "vfinstance", "vfstartedat"]

  @impl true
  def name, do: "delete"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :delete

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with {:ok, ref, _force?} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, _type} <- topic(cfg, ref),
         {:ok, _tip} <- existing(repo, ref),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with {:ok, ref, force?} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, type} <- topic(cfg, ref),
         {:ok, tip} <- existing(repo, ref),
         {:ok, parent_tip} <- existing(repo, type.parent),
         :ok <- merged_or_forced(repo, type, tip, parent_tip, force?),
         :ok <- not_checked_out(repo, ref),
         :ok <- remove_worktree(repo, ref, force?),
         :ok <-
           Store.transact(
             repo,
             [{:delete, "refs/heads/" <> ref, tip}],
             Reflog.message("delete", cx.event_id)
           ),
         :ok <- unset_keys(repo, ref) do
      {:ok, :pass,
       Emit.emit_flow(cx, :delete, [%{name: "refs/heads/" <> ref, old: tip, new: nil}])}
    end
  end

  defp parse([ref]), do: {:ok, ref, false}
  defp parse([ref, "-f"]), do: {:ok, ref, true}

  defp parse(_args),
    do: {:error, FlowError.usage("delete takes a topic reference, and -f to abandon it")}

  defp topic(cfg, ref) do
    case TopicType.for_branch(cfg.types, ref) do
      nil -> {:error, FlowError.usage("#{ref} is not a topic branch")}
      type -> {:ok, type}
    end
  end

  defp existing(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> {:error, FlowError.refused("there is no branch #{branch}")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  defp merged_or_forced(_repo, _type, _tip, _parent_tip, true), do: :ok

  defp merged_or_forced(repo, type, tip, parent_tip, false) do
    with {:ok, merged?} <- Store.ancestor?(repo, tip, parent_tip) do
      if merged?, do: :ok, else: unmerged(repo, type, tip, parent_tip)
    end
  end

  defp unmerged(repo, type, tip, parent_tip) do
    with {:ok, commits} <- Store.log_range(repo, tip, parent_tip) do
      count = length(commits)
      noun = if count == 1, do: "commit", else: "commits"

      {:error,
       FlowError.refused(
         "#{type.name} branch has #{count} #{noun} that #{type.parent} does not have " <>
           "(rule: a topic is deleted once it is merged into its parent; -f abandons it)"
       )}
    end
  end

  defp not_checked_out(repo, ref) do
    case Store.head_branch(repo) do
      {:ok, ^ref} ->
        {:error, FlowError.refused("#{ref} is checked out here: check out another branch first")}

      {:ok, _other} ->
        :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp remove_worktree(repo, ref, force?) do
    with {:ok, worktrees} <- Store.worktrees(repo) do
      case worktrees do
        %{^ref => path} -> Worktree.remove(repo, path, force?)
        _none -> :ok
      end
    end
  end

  defp unset_keys(repo, ref) do
    Enum.reduce_while(@topic_keys, :ok, fn name, :ok ->
      case Store.config_unset(repo, "gitflow.branch.#{ref}.#{name}") do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
