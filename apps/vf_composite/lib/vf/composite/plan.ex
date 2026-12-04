defmodule Vf.Composite.Plan do
  @moduledoc """
  The plans of the composite verbs (C12). A plan is `{:ok, branch, steps}`: the branch the run rebases
  (or `nil`), and the steps, in order. A plan refuses what the verb does not do, before anything moves.

  The base of a topic is the one it started from, `gitflow.branch.<topic>.base`, and the base of `dev`
  is its parent, `master`, as `vf log` reads them. A base branch that has no base refuses an update.

    * `rebase` and `sync` take a topic branch. `sync` fetches `origin`, fast-forwards `master` and `dev`
      to the remote's branches, fast-forwards `dev` to `master` when `branches.linear` is set, and then
      rebases the topic onto its base.
    * `update` takes the current branch, a topic or `dev`, and rebases it onto its base. A topic with no
      commits of its own moves forward by git's fast-forward, so no merge commit is made.

  Every rebase is followed by a remap of the attestations it moved.
  """

  alias Vf.Composite.Git
  alias Vf.Config
  alias Vf.Flow.{FlowConfig, FlowError, Store, TopicType}
  alias Vf.Pipeline.Repo

  @typedoc "A plan: the branch that the run rebases, or `nil`, and its steps."
  @type t :: {:ok, String.t() | nil, [Vf.Composite.State.step()]} | {:error, FlowError.t()}

  @doc "The plan of `vf rebase`: the current topic is rebased onto its base."
  @spec rebase(Repo.t(), Vf.Config.Policy.t()) :: t()
  def rebase(%Repo{} = repo, _policy) do
    with {:ok, branch} <- current(repo),
         {:ok, _type} <- topic(repo, branch),
         {:ok, base} <- base(repo, branch, "#{branch} has no base to rebase onto") do
      rebase_steps(repo, branch, base, [])
    end
  end

  @doc "The plan of `vf update`: the current branch, a topic or `dev`, is rebased onto its base."
  @spec update(Repo.t(), Vf.Config.Policy.t()) :: t()
  def update(%Repo{} = repo, _policy) do
    with {:ok, branch} <- current(repo),
         {:ok, base} <- base(repo, branch, "#{branch} has no base to update from") do
      rebase_steps(repo, branch, base, [])
    end
  end

  @doc "The plan of `vf sync`: the remote is fetched, the base branches are brought up to it, and the topic is rebased."
  @spec sync(Repo.t(), Vf.Config.Policy.t()) :: t()
  def sync(%Repo{} = repo, policy) do
    with {:ok, branch} <- current(repo),
         {:ok, _type} <- topic(repo, branch),
         {:ok, base} <- base(repo, branch, "#{branch} has no base to sync onto") do
      master = FlowConfig.branch_name(:master)
      dev = FlowConfig.branch_name(:dev)

      fetched = [
        {:fetch},
        {:fast_forward, master, "refs/remotes/origin/" <> master},
        {:fast_forward, dev, "refs/remotes/origin/" <> dev}
      ]

      linear =
        if Config.value(policy, "branches.linear") == {:bool, false},
          do: [],
          else: [{:fast_forward, dev, "refs/heads/" <> master}]

      rebase_steps(repo, branch, base, fetched ++ linear)
    end
  end

  # The steps that rebase `branch` onto `base`, after `before`. The base has to exist now, so a
  # missing base is refused before anything moves.
  defp rebase_steps(repo, branch, base, before) do
    with {:ok, _tip} <- Git.require_branch(repo, base),
         do: {:ok, branch, before ++ [{:rebase, base}, {:remap}]}
  end

  defp current(repo) do
    case Store.head_branch(repo) do
      {:ok, nil} -> {:error, FlowError.refused("HEAD is detached: check out a branch first")}
      {:ok, branch} -> {:ok, branch}
      {:error, _reason} = error -> error
    end
  end

  defp topic(repo, branch) do
    with {:ok, cfg} <- FlowConfig.load_initialized(repo) do
      case TopicType.for_branch(cfg.types, branch) do
        nil -> {:error, FlowError.refused("#{branch} is not a topic branch")}
        type -> {:ok, type}
      end
    end
  end

  # The recorded base of a topic, or the parent of a base branch. A branch with neither has no base.
  defp base(repo, branch, refusal) do
    with {:ok, settings} <- Store.config(repo, "^gitflow\\.branch\\.") do
      settings = Map.new(settings)

      case settings["gitflow.branch.#{branch}.base"] ||
             settings["gitflow.branch.#{branch}.parent"] do
        nil -> {:error, FlowError.refused(refusal)}
        base -> {:ok, base}
      end
    end
  end
end
