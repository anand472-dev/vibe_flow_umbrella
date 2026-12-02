defmodule Vf.Config.Runtime do
  @moduledoc """
  Maps variables named `<NS>__<SEG>__<SEG>...` to policy keys (design §9).

  The process environment and `.env` use the same names, so the same mapping serves
  both. A variable is policy only when it has the namespace prefix, two underscores
  between segments, and no empty segment. Control variables are never policy.
  """

  @control ["VF_NO_FLUSH", "VF__ACTOR_FLAG", "VF__VERSION"]

  @doc """
  Returns `{key, value}` pairs for the variables of a namespace. Without a
  namespace, no variable is policy.
  """
  @spec pairs(%{String.t() => String.t()}, String.t() | nil) :: [{String.t(), String.t()}]
  def pairs(_vars, nil), do: []

  def pairs(vars, namespace) do
    prefix = String.upcase(namespace) <> "__"

    Enum.flat_map(vars, fn {name, value} ->
      case policy_key(name, prefix) do
        nil -> []
        key -> [{key, value}]
      end
    end)
  end

  defp policy_key(name, prefix) do
    rest = String.replace_prefix(name, prefix, "")
    segments = String.split(rest, "__")

    if rest != name and name not in @control and Enum.all?(segments, &(&1 != "")) do
      Enum.map_join(segments, ".", &String.downcase/1)
    end
  end
end
