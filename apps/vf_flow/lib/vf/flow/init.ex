defmodule Vf.Flow.Init do
  @moduledoc """
  `vf init` (C11, FB-1, FB-2, FB-15). It writes the branch model to the `gitflow.*` keys, creates
  `master` and `dev` where they do not exist, sets `core.logAllRefUpdates` to `always`, and excludes
  `.wt/`. With `--namespace <name>` it also writes `vf.namespace`.

  A repository with hooks gets a warning on stderr. The hooks are not run, and none is installed.
  `dev` takes `autoupdate`, and `downstreamstrategy` is `rebase` when `branches.linear` is set.

  A new `master` starts at the commit that the remote's HEAD names (`refs/remotes/origin/HEAD`, which a
  clone keeps), even when no local branch has that name. Without one, `master` starts at HEAD. When
  neither names a commit, `master` gets a root commit of the index, made without hooks, and HEAD is
  pointed at it. The run must be inside a repository: the
  pipeline gives an action no directory when it has no repository, so a directory outside one is refused
  (a gap in the pipeline's context, not a choice of this verb).
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Flow.{FlowConfig, FlowError, Store, TopicType, Worktree}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  @impl true
  def name, do: "init"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :init

  @impl true
  def preflight(%Cx{argv: [_name | args]} = cx) do
    with {:ok, _namespace} <- parse(args), do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: [_name | args], repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, namespace} <- parse(args),
         :ok <- warn_hooks(repo),
         {:ok, created} <- create_branches(repo, cx.event_id),
         :ok <-
           FlowConfig.write_keys(repo, %FlowConfig{
             initialized: true,
             base: :dev,
             types: TopicType.topic_types()
           }),
         :ok <- settings(repo, policy, namespace),
         :ok <- Worktree.exclude(repo) do
      {:ok, :pass, Emit.emit_flow(cx, :init, created)}
    end
  end

  defp parse([]), do: {:ok, nil}
  defp parse(["--namespace", namespace]) when namespace != "", do: {:ok, namespace}

  defp parse(_args),
    do: {:error, FlowError.usage("init takes no arguments, or --namespace <name>")}

  defp warn_hooks(repo) do
    with {:ok, dir} <- Store.git_path(repo, "hooks") do
      case hook_names(dir) do
        [] ->
          :ok

        names ->
          IO.write(
            :stderr,
            "WARN hooks exist (#{Enum.join(names, ", ")}): vf init does not run them or install its own\n"
          )

          :ok
      end
    end
  end

  defp hook_names(dir) do
    case File.ls(dir) do
      {:ok, names} -> names |> Enum.sort() |> Enum.reject(&String.ends_with?(&1, ".sample"))
      {:error, _reason} -> []
    end
  end

  # master is kept when it exists. dev starts at master, when dev does not exist.
  defp create_branches(repo, event_id) do
    with {:ok, master, created_master} <- ensure_master(repo, event_id),
         {:ok, created_dev} <- ensure_dev(repo, master, event_id) do
      {:ok, created_master ++ created_dev}
    end
  end

  defp ensure_master(repo, event_id) do
    case Store.tip(repo, FlowConfig.branch_name(:master)) do
      {:ok, nil} -> create_master(repo, event_id)
      {:ok, commit} -> {:ok, commit, []}
      {:error, _reason} = error -> error
    end
  end

  defp create_master(repo, event_id) do
    with {:ok, head} <- Store.head_commit(repo),
         {:ok, remote} <- Store.remote_head(repo),
         {:ok, commit} <- master_commit(repo, remote, head),
         :ok <- create(repo, FlowConfig.branch_name(:master), commit, event_id),
         :ok <- point_head(repo, remote, head) do
      {:ok, commit, [moved(FlowConfig.branch_name(:master), commit)]}
    end
  end

  # The remote's HEAD is the start of master when the clone knows one. Otherwise master starts at HEAD, and
  # a HEAD that names no commit gets a root commit of the index.
  defp master_commit(_repo, remote, _head) when is_binary(remote), do: {:ok, remote}
  defp master_commit(_repo, nil, head) when is_binary(head), do: {:ok, head}
  defp master_commit(repo, nil, nil), do: Store.commit_index(repo, "vf: init")

  # HEAD names master when master got the root commit, so the root commit is reachable from the branch. A
  # master that starts at the remote's HEAD leaves an unborn HEAD unborn: the empty index has no tree of it.
  defp point_head(repo, nil, nil) do
    with {:ok, _output} <-
           Store.run(repo, [
             "symbolic-ref",
             "HEAD",
             "refs/heads/" <> FlowConfig.branch_name(:master)
           ]),
         do: :ok
  end

  defp point_head(_repo, _remote, _head), do: :ok

  defp ensure_dev(repo, master, event_id) do
    case Store.tip(repo, FlowConfig.branch_name(:dev)) do
      {:ok, nil} ->
        with :ok <- create(repo, FlowConfig.branch_name(:dev), master, event_id),
             do: {:ok, [moved(FlowConfig.branch_name(:dev), master)]}

      {:ok, _commit} ->
        {:ok, []}

      {:error, _reason} = error ->
        error
    end
  end

  defp create(repo, branch, commit, event_id) do
    Store.transact(
      repo,
      [{:create, "refs/heads/" <> branch, commit}],
      Reflog.message("init", event_id)
    )
  end

  defp moved(branch, commit), do: %{name: "refs/heads/" <> branch, old: nil, new: commit}

  defp settings(repo, policy, namespace) do
    dev = FlowConfig.branch_name(:dev)

    pairs =
      [
        {"core.logAllRefUpdates", "always"},
        {"gitflow.branch.#{dev}.autoupdate", "true"}
      ] ++ strategy(policy, dev) ++ namespace_pair(namespace)

    Store.config_set_all(repo, pairs)
  end

  defp strategy(policy, dev) do
    if Config.value(policy, "branches.linear") == {:bool, false},
      do: [],
      else: [{"gitflow.branch.#{dev}.downstreamstrategy", "rebase"}]
  end

  defp namespace_pair(nil), do: []
  defp namespace_pair(namespace), do: [{"vf.namespace", namespace}]
end
