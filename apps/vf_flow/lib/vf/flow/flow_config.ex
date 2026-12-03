defmodule Vf.Flow.FlowConfig do
  @moduledoc """
  The branch model of a repository (C11, D1, D4): the base branch, and the topic types with their
  parents, start points and prefixes.

  The model is read from the `gitflow.*` keys of the repository (`load/1`) and written by `vf init`
  (`write_keys/2`). The keys are:

    * `gitflow.initialized`: `true` once `vf init` has run.
    * `gitflow.base`: the base branch, `dev` or `master`. Topic branches start from it by default.
    * `gitflow.branch.<name>.type`: `base` for `master` and `dev`, with `gitflow.branch.dev.parent`
      set to `master`; `topic` for a topic type, with `prefix`, `parent`, `startpoint`, `tag` and
      `worktreePath` under `gitflow.branch.<type>.`.

  Git lists a variable name in lower case, so a key is read in lower case (`worktreepath`) even where
  it is written in the spelling of this module (`worktreePath`).

  The keys of one topic branch, `gitflow.branch.<branch>.base`, `.vfInstance` and `.vfStartedAt`,
  are written by `start` and read through `Vf.Flow.Store`. A repository with no `gitflow.initialized`
  has the default model, with `initialized: false`.

  The `flow.*` policy keys are not read here. They are policy data (`Vf.Config`), not the model.
  """

  alias Vf.Flow.{FlowError, Store, TopicType}
  alias Vf.Pipeline.Repo

  @branch_key ~r/^gitflow\.branch\.([^.]+)\.type$/

  defstruct initialized: false, base: :dev, types: []

  @type base :: :master | :dev
  @type t :: %__MODULE__{initialized: boolean(), base: base(), types: [TopicType.t()]}

  @doc "Returns the branch name of a base: `master` is the root and `dev` is the base topics start from."
  @spec branch_name(base()) :: String.t()
  def branch_name(:master), do: "master"
  def branch_name(:dev), do: "dev"

  @doc "Returns the model of `repo`, read from its `gitflow.*` keys."
  @spec load(Repo.t()) :: {:ok, t()} | {:error, FlowError.t()}
  def load(repo) do
    with {:ok, entries} <- Store.config(repo, "^gitflow\\."), do: from_entries(Map.new(entries))
  end

  @doc """
  Returns the model of `repo` for a verb that changes or reads branches. A repository that `vf init`
  has not set up is refused.
  """
  @spec load_initialized(Repo.t()) :: {:ok, t()} | {:error, FlowError.t()}
  def load_initialized(repo) do
    case load(repo) do
      {:ok, %__MODULE__{initialized: true} = cfg} ->
        {:ok, cfg}

      {:ok, %__MODULE__{}} ->
        {:error, FlowError.refused("the repository is not initialized: run init first")}

      {:error, _reason} = error ->
        error
    end
  end

  @doc "Returns the topic type named `name` in the model, or `nil`."
  @spec type(t(), String.t()) :: TopicType.t() | nil
  def type(%__MODULE__{types: types}, name), do: Enum.find(types, &(&1.name == name))

  @doc "Writes the model to the `gitflow.*` keys of `repo`. Only `vf init` calls it."
  @spec write_keys(Repo.t(), t()) :: :ok | {:error, FlowError.t()}
  def write_keys(repo, %__MODULE__{} = cfg) do
    pairs =
      [
        {"gitflow.initialized", "true"},
        {"gitflow.base", branch_name(cfg.base)},
        {"gitflow.branch.master.type", "base"},
        {"gitflow.branch.dev.type", "base"},
        {"gitflow.branch.dev.parent", branch_name(:master)}
      ] ++ Enum.flat_map(cfg.types, &type_pairs/1)

    Store.config_set_all(repo, pairs)
  end

  defp from_entries(%{"gitflow.initialized" => "true"} = map) do
    with {:ok, base} <- base(map) do
      {:ok, %__MODULE__{initialized: true, base: base, types: types(map)}}
    end
  end

  defp from_entries(_map),
    do: {:ok, %__MODULE__{initialized: false, base: :dev, types: TopicType.topic_types()}}

  defp base(map) do
    case Map.get(map, "gitflow.base", "dev") do
      "dev" ->
        {:ok, :dev}

      "master" ->
        {:ok, :master}

      other ->
        {:error,
         FlowError.usage("gitflow.base names #{other}, which is not a base branch of the model")}
    end
  end

  # The types come in the order of the default table, and a type that is not in it comes last, by name.
  defp types(map) do
    order =
      TopicType.topic_types()
      |> Enum.with_index()
      |> Map.new(fn {type, index} -> {type.name, index} end)

    names = for {key, "topic"} <- map, [_full, name] <- Regex.scan(@branch_key, key), do: name

    names
    |> Enum.sort_by(&{Map.get(order, &1, map_size(order)), &1})
    |> Enum.map(&type_from(map, &1))
    |> Enum.reject(&is_nil/1)
  end

  defp type_from(map, name) do
    prefix = "gitflow.branch.#{name}."
    fields = Map.new(["prefix", "parent", "startpoint"], &{&1, map[prefix <> &1]})

    if Enum.all?(fields, fn {_field, value} -> is_binary(value) end) do
      %TopicType{
        name: name,
        prefix: fields["prefix"],
        parent: fields["parent"],
        start_point: fields["startpoint"],
        tag: map[prefix <> "tag"] == "true",
        worktree_path: map[prefix <> "worktreepath"] || TopicType.worktree_template()
      }
    end
  end

  defp type_pairs(%TopicType{name: name} = type) do
    prefix = "gitflow.branch.#{name}."

    [
      {prefix <> "type", "topic"},
      {prefix <> "prefix", type.prefix},
      {prefix <> "parent", type.parent},
      {prefix <> "startpoint", type.start_point},
      {prefix <> "tag", to_string(type.tag)},
      {prefix <> "worktreePath", type.worktree_path}
    ]
  end
end
