defmodule Vf.Flow.Status do
  @moduledoc """
  `vf status` (C11, FB-13): prints the branch model of the repository, the base branches and the topic
  branches, with their parents, their recorded bases and their worktrees. It is read-only: it moves no
  ref and writes no config (I4). The output is `Vf.Flow.StatusView.render/1`.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, StatusView, Store, TopicType}
  alias Vf.Pipeline.{Cx, Repo}

  @impl true
  def name, do: "status"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with :ok <- no_arguments(args),
         {:ok, _cfg} <- FlowConfig.load_initialized(repo),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{repo: %Repo{} = repo} = cx) do
    with {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, view} <- view(repo, cfg) do
      {:ok, :pass, Cx.say(cx, StatusView.render(view))}
    end
  end

  defp no_arguments([]), do: :ok
  defp no_arguments(_args), do: {:error, FlowError.usage("status takes no arguments")}

  defp view(repo, cfg) do
    with {:ok, names} <- Store.branches(repo),
         {:ok, worktrees} <- Store.worktrees(repo),
         {:ok, settings} <- Store.config(repo, "^gitflow\\.branch\\.") do
      settings = Map.new(settings)
      base_names = [FlowConfig.branch_name(:master), FlowConfig.branch_name(:dev)]

      bases =
        for name <- base_names, name in names, do: base_entry(name, settings, worktrees, repo)

      topics =
        for name <- Enum.sort(names),
            type = TopicType.for_branch(cfg.types, name),
            type != nil,
            do: topic_entry(name, type, settings, worktrees, repo)

      {:ok, %StatusView{branches: bases ++ topics}}
    end
  end

  defp base_entry(name, settings, worktrees, repo) do
    %{
      name: name,
      type: "base",
      parent: settings["gitflow.branch.#{name}.parent"],
      base: nil,
      worktree: worktree(worktrees, name, repo)
    }
  end

  defp topic_entry(name, type, settings, worktrees, repo) do
    %{
      name: name,
      type: type.name,
      parent: type.parent,
      base: settings["gitflow.branch.#{name}.base"],
      worktree: worktree(worktrees, name, repo)
    }
  end

  defp worktree(worktrees, name, repo) do
    case worktrees do
      %{^name => path} -> Path.relative_to(path, repo.root)
      _none -> nil
    end
  end
end
