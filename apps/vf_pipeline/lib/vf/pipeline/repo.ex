defmodule Vf.Pipeline.Repo do
  @moduledoc """
  The repository a run acts on (C06, step 1).

  It holds the root, the handle that every git call takes, and the backend module that the policy
  selects for the command (`Vf.Config.git_backend/2`). Its id, branch and worktree are read when the
  record is written, so an action that creates a branch is recorded under that branch.
  """

  alias Vf.Git
  alias Vf.Git.Backend

  @enforce_keys [:root, :handle, :backend]
  defstruct [:root, :handle, :backend]

  @type t :: %__MODULE__{root: Path.t(), handle: Backend.handle(), backend: module()}

  @doc "Returns the root of the repository at or above `cwd`, or `nil` when `cwd` is not in one."
  @spec discover(Path.t(), Backend.env()) :: Path.t() | nil
  def discover(cwd, env) do
    case Git.impl(:wrapper).root(Backend.handle(cwd, env)) do
      {:ok, root} -> root
      {:error, _reason} -> nil
    end
  end

  @doc "Returns the repository at `root`, read through `backend`, with the environment `env`."
  @spec new(Path.t(), Backend.env(), module()) :: t()
  def new(root, env, backend) do
    %__MODULE__{root: root, handle: Backend.handle(root, env), backend: backend}
  end

  @doc "Returns the repository id `r:<hash>` (C01): the root commit and the origin URL, hashed."
  @spec id(t()) :: String.t()
  def id(%__MODULE__{} = repo) do
    Vf.Schema.repo_id(root_commit(repo), origin(repo))
  end

  @doc "Returns the branch that HEAD names. It is `nil` for a detached HEAD or a repository with no commit."
  @spec branch(t()) :: String.t() | nil
  def branch(%__MODULE__{backend: backend, handle: handle}) do
    case backend.head(handle) do
      {:ok, %{branch: branch}} -> branch
      {:error, _reason} -> nil
    end
  end

  # A repository with no commit has no root commit, and the id is hashed from the empty string.
  defp root_commit(%__MODULE__{backend: backend, handle: handle}) do
    case backend.run(handle, ["rev-list", "--max-parents=0", "HEAD"]) do
      {:ok, %{status: 0, stdout: out}} -> out |> String.split("\n", trim: true) |> List.first("")
      _failed -> ""
    end
  end

  # The origin is read from the local config only, so a global remote.origin.url does not change the
  # id of a repository. The last entry is the value `git config --get` gives. An origin that cannot be
  # read counts as no origin, as an unset one does.
  defp origin(%__MODULE__{backend: backend, handle: handle}) do
    case backend.config_list(handle, "^remote\\.origin\\.url$") do
      {:ok, [_ | _] = entries} -> entries |> List.last() |> elem(1)
      _unset_or_error -> nil
    end
  end
end
