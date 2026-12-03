defmodule Vf.Flow.Clone do
  @moduledoc """
  `vf clone URL DIR` (C11, handover vf_clone). It clones the repository at `URL` into `DIR`. When the
  remote has a `dev` branch, the clone then checks it out, otherwise the clone stays on the remote's
  default branch. Then it runs `vf init` in the new repository.

  The run needs no repository (`:no_repo`), so it starts outside one. `DIR` is the argument. A relative
  `DIR` is taken from the directory the run started in (`Vf.Pipeline.Cx.cwd`). `DIR` must be absent or
  an empty directory. Anything else at that path is refused with exit 2 before anything runs.

  The clone runs on the backend that the policy selects for `clone` (`Vf.Config.git_backend/2`). When
  that backend refuses, the refusal is the run's error, with exit 2. A clone that git fails exits 1. Its
  message goes to standard error, as `vf clone: git could not clone the repository: ...`, and nothing is
  left behind: a directory the clone made is removed, and an empty directory that was there before stays
  empty. A checkout of `dev` that fails after a clone succeeds exits 2, and the clone stays. An init that
  fails after a clone succeeds also exits 2, and the clone stays. The message of either names `DIR`.

  The init runs with the policy the run loaded. For a clone that is the user file and the defaults, so the
  new repository's own policy file is not read by that init. The run records the new repository, and its
  command event names it.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Flow.{FlowConfig, FlowError, Init}
  alias Vf.Git.Backend
  alias Vf.Pipeline.{Cx, Repo}

  @usage "usage: clone URL DIR"

  @impl true
  def name, do: "clone"

  @impl true
  def needs, do: :no_repo

  @impl true
  def mutation, do: :clone

  @impl true
  def preflight(%Cx{argv: ["clone", _url, dir], cwd: cwd} = cx) do
    if available?(Path.expand(dir, cwd)),
      do: {:ok, cx},
      else: {:error, FlowError.refused("#{dir} is not an empty directory: clone needs one")}
  end

  def preflight(_cx), do: {:error, FlowError.usage(@usage)}

  @impl true
  def act(%Cx{argv: ["clone", url, dir], cwd: cwd, env: env, policy: policy} = cx) do
    dest = Path.expand(dir, cwd)
    existed? = File.exists?(dest)
    backend = Vf.Git.impl(Config.git_backend(policy, "clone"))

    case backend.clone(Backend.handle(cwd, env), url, dest) do
      {:ok, _dest} ->
        repo = Repo.new(dest, env, backend)

        with :ok <- base_branch(repo, dir),
             do: init(cx, repo, dir)

      {:error, {:not_available, _message} = error} ->
        {:error, error}

      {:error, reason} ->
        unless existed?, do: File.rm_rf(dest)
        {:failed, message} = FlowError.failed("git could not clone the repository", reason)
        IO.write(:stderr, "vf clone: #{message}\n")
        {:ok, {:error, :clone}, cx}
    end
  end

  # The clone is on the remote's default branch. When the remote has dev, the clone moves to dev, the
  # base branch of the model. `git switch` makes the local dev from the remote-tracking dev that the clone
  # made, and the check reads that ref, so a remote without dev is left alone.
  defp base_branch(%Repo{backend: backend, handle: handle}, dir) do
    dev = FlowConfig.branch_name(:dev)
    remote = "refs/remotes/origin/" <> dev

    with {:ok, refs} <- backend.refs(handle, remote),
         :ok <- maybe_switch(Enum.any?(refs, &(&1.name == remote)), backend, handle, dev) do
      :ok
    else
      {:error, reason} ->
        {:error,
         FlowError.failed(
           "the clone stays in #{dir}, but #{dev} could not be checked out",
           reason
         )}
    end
  end

  defp maybe_switch(true, backend, handle, dev), do: backend.switch(handle, dev)
  defp maybe_switch(false, _backend, _handle, _dev), do: :ok

  # The new repository is the run's repository from here on, so the record names it. A failed init keeps
  # the clone, and its message names the directory, as a failed dev checkout does.
  defp init(cx, repo, dir) do
    init_cx = %{cx | argv: ["init"], repo: repo}

    with {:ok, init_cx} <- Init.preflight(init_cx),
         {:ok, :pass, init_cx} <- Init.act(init_cx) do
      {:ok, :pass, %{init_cx | argv: cx.argv}}
    else
      {:error, {tag, message}} -> {:error, {tag, "the clone stays in #{dir}: #{message}"}}
    end
  end

  defp available?(dest), do: not File.exists?(dest) or File.ls(dest) == {:ok, []}
end
