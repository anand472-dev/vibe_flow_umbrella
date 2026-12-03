defmodule Vf.Flow.TopicType do
  @moduledoc """
  A topic type of the branch model (C11, D4): its name, the branch it merges into (`parent`), the
  branch a new topic starts from (`start_point`), the prefix its branch names carry, whether its
  finish is tagged (`tag`), and the worktree template of its branches.

  `topic_types/0` is the default table, which `vf init` writes to the `gitflow.*` keys. The model
  that a repository uses is read from those keys (`Vf.Flow.FlowConfig.load/1`), so a type is only
  known when its keys are present.

  A type is versioned when it is tagged: a `release` or `hotfix` branch is named by its version.
  """

  @worktree_template ".wt/{{ branch }}"

  defstruct [:name, :parent, :start_point, :prefix, :tag, :worktree_path]

  @type t :: %__MODULE__{
          name: String.t(),
          parent: String.t(),
          start_point: String.t(),
          prefix: String.t(),
          tag: boolean(),
          worktree_path: String.t()
        }

  @doc """
  Returns the default topic types, in the order of the table: `feature` and `bugfix` from `dev`,
  `release` into `master` from `dev`, `hotfix` and `support` from and into `master`.
  """
  @spec topic_types() :: [t()]
  def topic_types do
    [
      topic("feature", "dev", "dev", false),
      topic("bugfix", "dev", "dev", false),
      topic("release", "master", "dev", true),
      topic("hotfix", "master", "master", true),
      topic("support", "master", "master", false)
    ]
  end

  @doc """
  Returns the type of `branch` from `types`: the one whose prefix is the longest prefix of the name,
  or `nil` when no prefix matches. A longer prefix wins, so a name is never read as a shorter type.
  """
  @spec for_branch([t()], String.t()) :: t() | nil
  def for_branch(types, branch) do
    case Enum.filter(types, &String.starts_with?(branch, &1.prefix)) do
      [] -> nil
      matches -> Enum.max_by(matches, &String.length(&1.prefix))
    end
  end

  @doc "Returns true when a branch of the type is named by a version."
  @spec versioned?(t()) :: boolean()
  def versioned?(%__MODULE__{tag: tag}), do: tag

  @doc """
  Returns which part of the version a new branch of the type raises: a release takes the next minor
  version, and any other versioned type takes the next patch.
  """
  @spec version_bump(t()) :: :minor | :patch
  def version_bump(%__MODULE__{name: "release"}), do: :minor
  def version_bump(%__MODULE__{}), do: :patch

  @doc "Returns the worktree path template that the defaults write, `.wt/{{ branch }}`."
  @spec worktree_template() :: String.t()
  def worktree_template, do: @worktree_template

  @doc "Returns the worktree path of `branch` of the type, relative to the repository root."
  @spec worktree_dir(t(), String.t()) :: String.t()
  def worktree_dir(%__MODULE__{worktree_path: template}, branch) do
    String.replace(template, "{{ branch }}", branch)
  end

  defp topic(name, parent, start_point, tag) do
    %__MODULE__{
      name: name,
      parent: parent,
      start_point: start_point,
      prefix: name <> "/",
      tag: tag,
      worktree_path: @worktree_template
    }
  end
end
