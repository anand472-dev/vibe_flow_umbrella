defmodule Vf.Config.Document do
  @moduledoc """
  Flattens a decoded policy object into dotted key and raw value pairs (design §10).

  A nested object joins its keys with dots, so `{"commit": {"max_lines": 5}}` and
  the literal top-level key `"commit.max_lines"` give the same pair. An empty object
  is kept only when it declares a flow branch, such as `flow.topic.hotfix`.
  """

  alias Vf.Config.Flow

  @doc """
  Returns the pairs of a policy object. `exclude` lists top-level keys that are not
  policy keys, such as `namespace` and `locked` in a repository policy file.
  """
  @spec pairs(map(), [String.t()]) :: [{String.t(), term()}]
  def pairs(object, exclude \\ []) do
    object
    |> Map.drop(exclude)
    |> walk(nil)
  end

  defp walk(object, prefix) do
    Enum.flat_map(object, fn {key, value} -> entries(join(prefix, key), value) end)
  end

  defp entries(key, %{} = object) when map_size(object) == 0 do
    if Flow.declaration?(key), do: [{key, object}], else: []
  end

  defp entries(key, %{} = object), do: walk(object, key)
  defp entries(key, value), do: [{key, value}]

  defp join(nil, key), do: key
  defp join(prefix, key), do: prefix <> "." <> key
end
