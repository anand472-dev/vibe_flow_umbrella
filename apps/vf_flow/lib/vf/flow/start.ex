defmodule Vf.Flow.Start do
  @moduledoc """
  `vf start` (C11, FB-3 to FB-7). It creates a topic branch from its type's start point, checks it
  out in a worktree at `.wt/<branch>`, and records three keys on the branch: `gitflow.branch.<b>.base`
  (the start point), `vfInstance` (the id of this start event, which is the instance id) and
  `vfStartedAt`. A versioned type named without a version takes the next minor version for a release,
  or the next patch for a hotfix, after the newest version tag on its parent (D13).

  `--carry` moves the uncommitted tracked changes into the new worktree. It applies the binary diff
  of the current HEAD with `git apply --index`, and then resets the current worktree. It never runs
  `git stash`. Untracked files stay where they are.

  When the environment has `VF_CD` (the shell function of `vf shell-init` sets it), the last step
  writes the worktree's absolute path into the file that `VF_CD` names, with no newline, so the shell
  moves into the worktree. With `VF_CD` unset or empty, nothing is written.

  The writes are steps (`Vf.Flow.Steps`): when one fails, the ones before it are undone, so no key or
  branch is left behind (I2). The path is written last, so a start that fails writes nothing to the file.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, Naming, Steps, Store, Worktree}
  alias Vf.Pipeline.{Cx, Emit, Reflog, Repo}

  # The environment variable that names the file the shell function reads the path from.
  @cd_var "VF_CD"
  @cd_error "could not write the worktree path"

  @impl true
  def name, do: "start"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :start

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, ref, _carry?} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, type, slug} <- Naming.resolve(cfg, policy, ref),
         :ok <- unused_slug(repo, type, slug),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: [_name | args], repo: %Repo{} = repo, policy: policy} = cx) do
    with {:ok, ref, carry?} <- parse(args),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, type, slug} <- Naming.resolve(cfg, policy, ref),
         {:ok, branch} <- branch_for(repo, type, slug, policy),
         :ok <- unused(repo, branch),
         {:ok, start_tip} <- start_tip(repo, type),
         {:ok, plan} <- plan(cx, repo, type, branch, start_tip, carry?),
         :ok <- Steps.run(steps(cx, repo, plan)) do
      {:ok, :pass,
       Emit.emit_flow(cx, :start, [%{name: "refs/heads/" <> branch, old: nil, new: start_tip}])}
    end
  end

  defp parse([ref]), do: {:ok, ref, false}
  defp parse([ref, "--carry"]), do: {:ok, ref, true}

  defp parse(_args),
    do:
      {:error, FlowError.usage("start takes a topic reference, and --carry to move the changes")}

  defp unused_slug(_repo, _type, nil), do: :ok
  defp unused_slug(repo, type, slug), do: unused(repo, type.prefix <> slug)

  defp unused(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> :ok
      {:ok, _commit} -> {:error, FlowError.refused("branch #{branch} already exists")}
      {:error, _reason} = error -> error
    end
  end

  defp branch_for(_repo, type, slug, _policy) when is_binary(slug), do: {:ok, type.prefix <> slug}

  defp branch_for(repo, type, nil, policy) do
    with {:ok, output} <- Store.run(repo, ["tag", "--merged", type.parent]) do
      tags = String.split(output, "\n", trim: true)
      {:ok, type.prefix <> Naming.next_version(type, tags, policy)}
    end
  end

  defp start_tip(repo, type) do
    case Store.tip(repo, type.start_point) do
      {:ok, nil} ->
        {:error, FlowError.refused("the start point #{type.start_point} does not exist")}

      {:ok, commit} ->
        {:ok, commit}

      {:error, _reason} = error ->
        error
    end
  end

  # The changes to carry are read before anything moves, so a failed read changes nothing.
  defp plan(cx, repo, type, branch, start_tip, carry?) do
    with {:ok, patch} <- carried(repo, carry?),
         {:ok, file} <- Store.git_path(repo, "vf-carry-#{cx.event_id}.patch") do
      {:ok,
       %{
         type: type,
         branch: branch,
         start_tip: start_tip,
         path: Worktree.path(repo, type, branch),
         started_at: DateTime.utc_now() |> DateTime.to_iso8601(),
         instance: cx.event_id,
         patch: patch,
         patch_file: file
       }}
    end
  end

  defp carried(_repo, false), do: {:ok, ""}
  defp carried(repo, true), do: Store.run(repo, ["diff", "--binary", "HEAD"])

  defp steps(cx, repo, plan) do
    ref = "refs/heads/" <> plan.branch
    message = Reflog.message("start", cx.event_id)

    [
      {fn -> Store.transact(repo, [{:create, ref, plan.start_tip}], message) end,
       fn -> Store.transact(repo, [{:delete, ref, plan.start_tip}], message) end}
    ] ++
      keys(repo, plan) ++
      [
        {fn -> Worktree.exclude(repo) end, fn -> :ok end},
        {fn -> Worktree.add(repo, plan.path, plan.branch) end,
         fn -> Worktree.remove(repo, plan.path, true) end}
      ] ++ carry(repo, plan) ++ cd(cx, plan)
  end

  # The path is written after everything else, so the shell moves only into a worktree that the start
  # completed. Nothing runs after it, so its undo has nothing to do.
  defp cd(cx, plan) do
    case Map.get(cx.env, @cd_var) do
      file when file in [nil, ""] ->
        []

      file ->
        [{fn -> write_file(file, plan.path, @cd_error) end, fn -> :ok end}]
    end
  end

  defp keys(repo, plan) do
    [
      {"base", plan.type.start_point},
      {"vfInstance", plan.instance},
      {"vfStartedAt", plan.started_at}
    ]
    |> Enum.map(fn {name, value} ->
      key = "gitflow.branch.#{plan.branch}.#{name}"
      {fn -> Store.config_set(repo, key, value) end, fn -> Store.config_unset(repo, key) end}
    end)
  end

  defp carry(_repo, %{patch: ""}), do: []

  defp carry(repo, plan) do
    file = plan.patch_file

    [
      {fn -> write_file(file, plan.patch, "could not stage the carried changes") end,
       fn -> File.rm(file) end},
      {fn -> ok(Store.run_at(repo, plan.path, ["apply", "--index", file])) end, fn -> :ok end},
      {fn -> ok(Store.run(repo, ["reset", "--hard", "--quiet"])) end, fn -> :ok end},
      {fn -> remove(file) end, fn -> :ok end}
    ]
  end

  defp remove(file) do
    _removed = File.rm(file)
    :ok
  end

  defp write_file(file, content, context) do
    case File.write(file, content) do
      :ok -> :ok
      {:error, reason} -> {:error, FlowError.failed(context, reason)}
    end
  end

  defp ok({:ok, _output}), do: :ok
  defp ok({:error, _reason} = error), do: error
end
