defmodule Vf.Composite.Plan do
  @moduledoc """
  The plans of the composite verbs (C12). A plan is `{:ok, branch, steps}`: the branch the run rebases
  (or `nil`), and the steps, in order. A plan refuses what the verb does not do, before anything moves.

  The base of a topic is the one it started from, `gitflow.branch.<topic>.base`, and the base of `dev`
  is its parent, `master`, as `vf log` reads them. A base branch that has no base refuses an update.

    * `rebase` takes a topic branch. `sync` takes the checked-out branch, a topic or a base (`master` or
      `dev`). It fetches `origin`, brings the checked-out branch up to `origin`'s copy when that is ahead,
      fast-forwards `master` and `dev` to the remote's branches, and fast-forwards `dev` to `master` when
      `branches.linear` is set. A topic is then rebased onto its base and retested; a base stops there.
    * `update` takes the current branch, a topic or `dev`, and rebases it onto its base. A topic with no
      commits of its own moves forward by git's fast-forward, so no merge commit is made.

  Every rebase is followed by a remap of the attestations it moved, and the retest, where a plan has
  one, comes before that remap.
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

  @doc """
  The plan of `vf sync`. The remote is fetched, and the checked-out branch is brought up to origin's copy of
  it when origin is ahead. The base branches are fast-forwarded. From a topic, the rebase and the retest
  follow. From `master` or `dev`, the run stops after the fast-forwards.
  """
  @spec sync(Repo.t(), Vf.Config.Policy.t()) :: t()
  def sync(%Repo{} = repo, policy) do
    with {:ok, branch} <- current(repo),
         {:ok, kind} <- kind(repo, branch) do
      master = FlowConfig.branch_name(:master)
      dev = FlowConfig.branch_name(:dev)

      fetched = [
        {:fetch},
        {:merge_ff, branch, "refs/remotes/origin/" <> branch},
        {:fast_forward, master, "refs/remotes/origin/" <> master},
        {:fast_forward, dev, "refs/remotes/origin/" <> dev}
      ]

      linear =
        if Config.value(policy, "branches.linear") == {:bool, false},
          do: [],
          else: [{:fast_forward, dev, "refs/heads/" <> master}]

      case kind do
        :base -> {:ok, nil, fetched ++ linear}
        :topic -> topic_sync(repo, branch, fetched ++ linear)
      end
    end
  end

  # A topic is rebased onto its base after the steps `before`, and retested before the remap.
  defp topic_sync(repo, branch, before) do
    with {:ok, base} <- base(repo, branch, "#{branch} has no base to sync onto"),
         do: rebase_steps(repo, branch, base, before, [{:retest}])
  end

  # A sync runs from a topic, which is rebased and retested, or from a base, `master` or `dev`, which only
  # brings the bases up to the remote. Any other branch is refused before anything moves.
  defp kind(repo, branch) do
    with {:ok, cfg} <- FlowConfig.load_initialized(repo) do
      cond do
        branch in [FlowConfig.branch_name(:master), FlowConfig.branch_name(:dev)] -> {:ok, :base}
        TopicType.for_branch(cfg.types, branch) != nil -> {:ok, :topic}
        true -> {:error, FlowError.refused("#{branch} is not a topic or base branch")}
      end
    end
  end

  # The steps that rebase `branch` onto `base`, after `before`, then `between` the rebase and the remap.
  # The base has to exist now, so a missing base is refused before anything moves.
  defp rebase_steps(repo, branch, base, before, between \\ []) do
    with {:ok, _tip} <- Git.require_branch(repo, base),
         do: {:ok, branch, before ++ [{:rebase, base}] ++ between ++ [{:remap}]}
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
