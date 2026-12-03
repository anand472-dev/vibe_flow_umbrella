defmodule Vf.Flow.Naming do
  @moduledoc """
  The names of the flow (C11, D13): the topic reference a verb is given, the patterns that the
  policy sets for a name and a version, and the version that a versioned topic takes when its
  reference names none.

  A topic reference is a branch name under a topic prefix, such as `feature/x-y`, or the bare name
  of a versioned type, such as `release`. A slug is checked against `branches.name_pattern`, and a
  version against `branches.version_pattern`. The longest prefix decides the type (see
  `Vf.Flow.TopicType.for_branch/2`).
  """

  alias Vf.Config
  alias Vf.Config.{Key, Policy}
  alias Vf.Flow.{FlowConfig, FlowError, TopicType}

  @doc """
  Resolves a topic reference against the model and the policy. Returns the type, and the slug, which
  is `nil` for a versioned type named without a version.
  """
  @spec resolve(FlowConfig.t(), Policy.t(), String.t()) ::
          {:ok, TopicType.t(), String.t() | nil} | {:error, FlowError.t()}
  def resolve(%FlowConfig{} = cfg, policy, ref) do
    with {:ok, type, slug} <- parse(cfg, ref),
         :ok <- validate(policy, type, slug) do
      {:ok, type, slug}
    end
  end

  @doc "Returns the next version of a versioned type, after the newest version in `tags`."
  @spec next_version(TopicType.t(), [String.t()], Policy.t()) :: String.t()
  def next_version(%TopicType{} = type, tags, policy) do
    pattern = pattern(policy, "branches.version_pattern")

    newest =
      [{0, 0, 0} | for(tag <- tags, Regex.match?(pattern, tag), do: version(tag))]
      |> Enum.max()

    {major, minor, patch} = bump(TopicType.version_bump(type), newest)
    "v#{major}.#{minor}.#{patch}"
  end

  defp parse(%FlowConfig{types: types}, ref) do
    case {Enum.find(types, &(&1.name == ref)), TopicType.for_branch(types, ref)} do
      {%TopicType{} = type, _prefixed} -> bare(type)
      {nil, %TopicType{} = type} -> named(type, ref)
      {nil, nil} -> {:error, FlowError.usage("#{ref} does not start with a topic prefix")}
    end
  end

  defp bare(type) do
    if TopicType.versioned?(type),
      do: {:ok, type, nil},
      else:
        {:error, FlowError.usage("#{type.name} needs a name, such as #{type.prefix}my-change")}
  end

  defp named(type, ref) do
    case String.replace_prefix(ref, type.prefix, "") do
      "" -> {:error, FlowError.usage("#{ref} has no name after #{type.prefix}")}
      slug -> {:ok, type, slug}
    end
  end

  defp validate(_policy, _type, nil), do: :ok

  defp validate(policy, type, slug) do
    key =
      if TopicType.versioned?(type), do: "branches.version_pattern", else: "branches.name_pattern"

    if Regex.match?(pattern(policy, key), slug),
      do: :ok,
      else: {:error, FlowError.usage("#{slug} does not match #{key}")}
  end

  defp pattern(policy, key) do
    {:ok, %{default: default}} = Key.lookup(key)

    source =
      case Config.value(policy, key) do
        {_tag, value} when is_binary(value) -> value
        nil -> default
      end

    Regex.compile!(source)
  end

  defp version(tag) do
    [major, minor, patch] =
      tag |> String.trim_leading("v") |> String.split(".") |> Enum.map(&String.to_integer/1)

    {major, minor, patch}
  end

  defp bump(:minor, {major, minor, _patch}), do: {major, minor + 1, 0}
  defp bump(:patch, {major, minor, patch}), do: {major, minor, patch + 1}
end
