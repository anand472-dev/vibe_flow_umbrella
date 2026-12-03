defmodule Vf.Flow.Rename do
  @moduledoc """
  `vf rename <from> <to>` (C11, FB-8, D11). It moves a topic branch, its worktree and its keys to a new
  name of the same type. The branch, the worktree and the keys move as steps (`Vf.Flow.Steps`): when the
  worktree cannot be moved, the branch and the keys go back, and the verb exits 2 with a usage error.

  The worktree of the topic is moved with `git worktree move`, and its HEAD is then pointed at the new
  branch, because the ref move alone does not change it.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, Naming, Steps, Store, TopicType, Worktree}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  # Git lists variable names in lower case, so the keys are matched in lower case.
  @topic_keys ["base", "vfinstance", "vfstartedat"]

  @impl true
  def name, do: "rename"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :rename

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, from, to} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, type} <- topic(cfg, from),
         {:ok, _tip} <- existing(repo, from),
         {:ok, _to_type, _slug} <- target(cfg, policy, type, to),
         {:ok, _tip} <- absent(repo, to),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: [_name | args], repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, from, to} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, type} <- topic(cfg, from),
         {:ok, tip} <- existing(repo, from),
         {:ok, _to_type, _slug} <- target(cfg, policy, type, to),
         {:ok, _tip} <- absent(repo, to),
         {:ok, worktrees} <- Store.worktrees(repo),
         {:ok, settings} <- Store.config(repo, "^gitflow\\.branch\\."),
         :ok <-
           Steps.run(
             steps(cx, repo, type, from, to, tip, Map.get(worktrees, from), Map.new(settings))
           ) do
      {:ok, :pass,
       Emit.emit_flow(cx, :rename, [
         %{name: "refs/heads/" <> from, old: tip, new: nil},
         %{name: "refs/heads/" <> to, old: nil, new: tip}
       ])}
    end
  end

  defp parse([from, to]), do: {:ok, from, to}
  defp parse(_args), do: {:error, FlowError.usage("rename takes a topic reference and a new one")}

  defp topic(cfg, from) do
    case TopicType.for_branch(cfg.types, from) do
      nil -> {:error, FlowError.usage("#{from} is not a topic branch")}
      type -> {:ok, type}
    end
  end

  defp target(cfg, policy, type, to) do
    case Naming.resolve(cfg, policy, to) do
      {:ok, ^type, nil} ->
        {:error, FlowError.usage("#{to} needs a name after #{type.prefix}")}

      {:ok, ^type, slug} ->
        {:ok, type, slug}

      {:ok, _other, _slug} ->
        {:error, FlowError.usage("rename keeps the type of the topic: #{to} is another type")}

      {:error, _reason} = error ->
        error
    end
  end

  defp existing(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> {:error, FlowError.refused("there is no branch #{branch}")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  defp absent(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> {:ok, nil}
      {:ok, _commit} -> {:error, FlowError.refused("branch #{branch} already exists")}
      {:error, _reason} = error -> error
    end
  end

  defp steps(cx, repo, type, from, to, tip, from_path, settings) do
    from_ref = "refs/heads/" <> from
    to_ref = "refs/heads/" <> to
    message = Reflog.message("rename", cx.event_id)
    to_path = Worktree.path(repo, type, to)

    [
      {fn ->
         Store.transact(repo, [{:create, to_ref, tip}, {:delete, from_ref, tip}], message)
       end,
       fn -> Store.transact(repo, [{:create, from_ref, tip}, {:delete, to_ref, tip}], message) end}
    ] ++
      worktree_steps(repo, from_path, to_path, from_ref, to_ref) ++
      key_steps(repo, from, to, settings)
  end

  defp worktree_steps(_repo, nil, _to_path, _from_ref, _to_ref), do: []

  defp worktree_steps(repo, from_path, to_path, from_ref, to_ref) do
    [
      {fn -> moved(Worktree.move(repo, from_path, to_path)) end,
       fn -> Worktree.move(repo, to_path, from_path) end},
      {fn -> ok(Store.run_at(repo, to_path, ["symbolic-ref", "HEAD", to_ref])) end,
       fn -> ok(Store.run_at(repo, to_path, ["symbolic-ref", "HEAD", from_ref])) end}
    ]
  end

  defp key_steps(repo, from, to, settings) do
    from_keys = Enum.map(@topic_keys, &"gitflow.branch.#{from}.#{&1}")

    settings
    |> Map.take(from_keys)
    |> Enum.flat_map(fn {from_key, value} ->
      to_key = String.replace_prefix(from_key, "gitflow.branch.#{from}.", "gitflow.branch.#{to}.")

      [
        {fn -> Store.config_set(repo, to_key, value) end,
         fn -> Store.config_unset(repo, to_key) end},
        {fn -> Store.config_unset(repo, from_key) end,
         fn -> Store.config_set(repo, from_key, value) end}
      ]
    end)
  end

  # A worktree that cannot move is the failure of the rename itself (D11), so it is a usage error.
  defp moved(:ok), do: :ok

  defp moved({:error, {_tag, message}}),
    do: {:error, {:usage, "could not move the worktree: #{message}"}}

  defp ok({:ok, _output}), do: :ok
  defp ok({:error, _reason} = error), do: error
end
