defmodule Vf.Config.Flow do
  @moduledoc """
  The branch-flow keys (design §11.3): `flow.<class>.<branch>.<field>`.

  The classes are `root` (master only), `base`, `support`, `release` and `topic`.
  Each class has its own fields. A branch that a layer names, even with a single
  field, takes the defaults of its class for every other field (design D32).
  """

  @classes ["root", "base", "support", "release", "topic"]
  @topic_types ["feature", "bugfix", "doc", "chore", "test", "ci", "nfr", "refactor"]
  @default_branches [
                      {"root", "master"},
                      {"base", "dev"},
                      {"support", "support"},
                      {"release", "release"}
                    ] ++ Enum.map(@topic_types, &{"topic", &1})

  @version_format "^v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$"
  @topic_format "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$"

  @root_fields [:upstream_strategy, :downstream_strategy, :tag, :worktree]
  @base_fields [:branched_from, :integrate_into | @root_fields]
  @named_fields @base_fields ++ [:prefix, :format]

  @doc """
  Returns the spec of a flow key, given the name without its `flow.` prefix. The
  name must be `<class>.<branch>.<field>` with a field that the class has.
  """
  @spec spec(String.t()) :: {:ok, Vf.Config.Key.spec()} | :error
  def spec(rest) do
    case String.split(rest, ".") do
      [class, branch, field] -> field_spec(class, branch, field)
      _other -> :error
    end
  end

  @doc """
  Returns the branches that a set of policy keys names, together with the default
  branches. Each branch is a `{class, branch}` pair.
  """
  @spec branches([String.t()]) :: [{String.t(), String.t()}]
  def branches(keys) do
    declared =
      for "flow." <> rest <- keys,
          [class, branch | _rest] <- [String.split(rest, ".")],
          do: {class, branch}

    Enum.uniq(@default_branches ++ declared)
  end

  @doc """
  Returns the raw default of every field of every valid branch in the list, as
  `{key, raw}` pairs.
  """
  @spec default_pairs([{String.t(), String.t()}]) :: [{String.t(), term()}]
  def default_pairs(branches) do
    for {class, branch} <- branches,
        valid_branch?(class, branch),
        field <- fields(class) do
      {"flow.#{class}.#{branch}.#{field}", default(class, branch, field)}
    end
  end

  @doc """
  Returns true when a key declares a branch with no fields, such as
  `flow.topic.hotfix`. A declaration is a key with exactly two parts after `flow.`.
  """
  @spec declaration?(String.t()) :: boolean()
  def declaration?("flow." <> rest), do: length(String.split(rest, ".")) == 2
  def declaration?(_key), do: false

  defp field_spec(class, branch, field) do
    with true <- valid_branch?(class, branch),
         {:ok, name} <- find_field(class, field) do
      {:ok,
       %{
         name: "flow.#{class}.#{branch}.#{name}",
         type: type(name),
         default: default(class, branch, name),
         nullable: false
       }}
    else
      _invalid -> :error
    end
  end

  defp valid_branch?(class, branch) do
    branch != "" and class in @classes and (class != "root" or branch == "master")
  end

  defp find_field(class, field) do
    case Enum.find(fields(class), &(Atom.to_string(&1) == field)) do
      nil -> :error
      name -> {:ok, name}
    end
  end

  defp fields("root"), do: @root_fields
  defp fields("base"), do: @base_fields
  defp fields("support"), do: @named_fields
  defp fields("release"), do: @named_fields
  defp fields("topic"), do: @named_fields ++ [:default_version_bump]

  defp type(field) when field in [:branched_from, :integrate_into], do: :branch_ref

  defp type(field) when field in [:upstream_strategy, :downstream_strategy],
    do: {:enum, ["ff", "rebase"]}

  defp type(:prefix), do: :str
  defp type(:format), do: :regex
  defp type(field) when field in [:tag, :worktree], do: :bool
  defp type(:default_version_bump), do: {:enum, ["major", "minor", "patch"]}

  defp default(class, _branch, :branched_from),
    do: if(class in ["base", "support"], do: "master", else: "dev")

  defp default(class, _branch, :integrate_into),
    do: if(class == "topic", do: "dev", else: "master")

  defp default(_class, _branch, :upstream_strategy), do: "ff"
  defp default(_class, _branch, :downstream_strategy), do: "rebase"
  defp default(_class, branch, :prefix), do: branch
  defp default(class, _branch, :format), do: if(class == "topic", do: @topic_format, else: @version_format)
  defp default(class, _branch, :tag), do: class != "topic"
  defp default(class, _branch, :worktree), do: class == "topic"
  defp default(_class, branch, :default_version_bump), do: if(branch == "feature", do: "minor", else: "patch")
end
