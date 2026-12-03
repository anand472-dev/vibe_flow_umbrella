defmodule Vf.Flow.Promote do
  @moduledoc """
  `vf promote` (C11, no FB row). It fast-forwards the parent of the base branch to the base branch, so
  `master` moves to `dev` locally. The parent is the one the model records for the base, in
  `gitflow.branch.<base>.parent`. `vf push` sends the result.

  The move is refused unless it is a fast-forward, and when the parent is checked out in a worktree,
  because the ref move would leave that worktree behind. Nothing moves when the parent already has the
  base's commit.

  The flow event has the operation `other`, because the schema has no `promote` operation.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, Store}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  @impl true
  def name, do: "promote"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :promote

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with :ok <- no_arguments(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, _parent} <- parent(repo, cfg),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with :ok <- no_arguments(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, parent} <- parent(repo, cfg),
         {:ok, base_tip} <- existing(repo, base_name(cfg)),
         {:ok, parent_tip} <- existing(repo, parent) do
      promote(cx, repo, parent, base_name(cfg), parent_tip, base_tip)
    end
  end

  defp base_name(cfg), do: FlowConfig.branch_name(cfg.base)

  defp no_arguments([]), do: :ok
  defp no_arguments(_args), do: {:error, FlowError.usage("promote takes no arguments")}

  defp parent(repo, cfg) do
    base = FlowConfig.branch_name(cfg.base)

    with {:ok, settings} <- Store.config(repo, "^gitflow\\.branch\\.#{base}\\.parent$") do
      case Map.new(settings)["gitflow.branch.#{base}.parent"] do
        nil -> {:error, FlowError.refused("#{base} has no parent to promote to")}
        parent -> {:ok, parent}
      end
    end
  end

  defp existing(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> {:error, FlowError.refused("there is no branch #{branch}")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  defp promote(cx, _repo, _parent, _base, same, same), do: {:ok, :pass, cx}

  defp promote(cx, repo, parent, base, parent_tip, base_tip) do
    with :ok <- fast_forward(repo, cx, parent, base, parent_tip, base_tip) do
      refs = [%{name: "refs/heads/" <> parent, old: parent_tip, new: base_tip}]
      {:ok, :pass, Emit.emit_flow(cx, :other, refs)}
    end
  end

  defp fast_forward(repo, cx, parent, base, parent_tip, base_tip) do
    with {:ok, true} <- Store.ancestor?(repo, parent_tip, base_tip) |> ff_only(parent, base),
         {:ok, worktrees} <- Store.worktrees(repo),
         :ok <- free(worktrees, parent) do
      Store.transact(
        repo,
        [{:update, "refs/heads/" <> parent, base_tip, parent_tip}],
        Reflog.message("promote", cx.event_id)
      )
    end
  end

  defp ff_only({:ok, true}, _parent, _base), do: {:ok, true}

  defp ff_only({:ok, false}, parent, base),
    do:
      {:error,
       FlowError.refused(
         "#{parent} cannot fast-forward to #{base}: rule: only a fast-forward moves #{parent}"
       )}

  defp ff_only({:error, _reason} = error, _parent, _base), do: error

  defp free(worktrees, parent) do
    case worktrees do
      %{^parent => path} ->
        {:error,
         FlowError.refused("#{parent} is checked out at #{path}: check it out elsewhere first")}

      _free ->
        :ok
    end
  end
end
