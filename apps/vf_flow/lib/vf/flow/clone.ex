defmodule Vf.Flow.Clone do
  @moduledoc """
  `vf clone URL DIR` (C11, handover vf_clone). It clones the repository at `URL` into `DIR`, and then
  runs `vf init` in the new repository.

  The run needs no repository (`:no_repo`), so it starts outside one. `DIR` is the argument. A relative
  `DIR` is taken from the directory the run started in (`Vf.Pipeline.Cx.cwd`). `DIR` must be absent or
  an empty directory. Anything else at that path is refused with exit 2 before anything runs.

  The clone runs on the backend that the policy selects for `clone` (`Vf.Config.git_backend/2`). When
  that backend refuses, the refusal is the run's error, with exit 2. A clone that git fails exits 1. Its
  message goes to standard error, as `vf clone: git could not clone the repository: ...`, and nothing is
  left behind: a directory the clone made is removed, and an empty directory that was there before stays
  empty. An init that fails after a clone succeeds exits 2, and the clone stays.

  The init runs with the policy the run loaded. For a clone that is the user file and the defaults, so the
  new repository's own policy file is not read by that init. The run records the new repository, and its
  command event names it.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Flow.{FlowError, Init}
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
        init(cx, backend, dest)

      {:error, {:not_available, _message} = error} ->
        {:error, error}

      {:error, reason} ->
        unless existed?, do: File.rm_rf(dest)
        {:failed, message} = FlowError.failed("git could not clone the repository", reason)
        IO.write(:stderr, "vf clone: #{message}\n")
        {:ok, {:error, :clone}, cx}
    end
  end

  # The new repository is the run's repository from here on, so the record names it.
  defp init(cx, backend, dest) do
    init_cx = %{cx | argv: ["init"], repo: Repo.new(dest, cx.env, backend)}

    with {:ok, init_cx} <- Init.preflight(init_cx),
         {:ok, :pass, init_cx} <- Init.act(init_cx) do
      {:ok, :pass, %{init_cx | argv: cx.argv}}
    end
  end

  defp available?(dest), do: not File.exists?(dest) or File.ls(dest) == {:ok, []}
end
