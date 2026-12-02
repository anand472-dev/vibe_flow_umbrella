defmodule Vf.Config.Layer do
  @moduledoc """
  Merges ordered layers into a policy (design §6, §7 steps 9 and 10).

  Layers come lowest rank first, and a later layer overrides an earlier one. A key
  that the repository policy file locks ignores the local, `.env` and runtime
  layers. The repository layer is ignored for the agent keys (design D17, D28).
  Each ignored value adds a warning.
  """

  alias Vf.Config.{Key, Policy}

  @locked_sources [:local, :dotenv, :runtime]
  @agent_keys ["commit.message.agent", "commit.message.assume_consent"]

  @doc """
  Resolves layers to a policy and its warnings. A value that is unset in the last
  layer that names a key is unset in the policy.
  """
  @spec resolve([{Policy.source(), %{String.t() => Key.value()}}], [String.t()]) ::
          {Policy.t(), [String.t()]}
  def resolve(layers, locked) do
    keys =
      layers
      |> Enum.flat_map(fn {_source, values} -> Map.keys(values) end)
      |> Enum.uniq()

    {values, sources, warnings} =
      Enum.reduce(keys, {%{}, %{}, []}, fn key, acc ->
        resolve_key(key, candidates(layers, key), locked, acc)
      end)

    {%Policy{values: values, sources: sources}, warnings}
  end

  defp candidates(layers, key) do
    for {source, values} <- layers, Map.has_key?(values, key), do: {source, Map.fetch!(values, key)}
  end

  defp resolve_key(key, candidates, locked, {values, sources, warnings}) do
    {kept, dropped} = filter(key, candidates, locked)
    warnings = warnings ++ dropped

    case List.last(kept) do
      nil -> {values, sources, warnings}
      {source, value} -> {Map.put(values, key, value), Map.put(sources, key, source), warnings}
    end
  end

  defp filter(key, candidates, locked) do
    defaults = for {:default, value} <- candidates, do: value

    {kept, dropped} =
      Enum.reduce(candidates, {[], []}, fn {source, value} = candidate, {kept, dropped} ->
        case dropped_by(key, source, value, defaults, locked) do
          :keep -> {[candidate | kept], dropped}
          {:drop, nil} -> {kept, dropped}
          {:drop, warning} -> {kept, [warning | dropped]}
        end
      end)

    {Enum.reverse(kept), Enum.reverse(dropped)}
  end

  # A repository value for an agent key is always dropped. It warns only when it
  # differs from the default, because then it would have changed the policy.
  defp dropped_by(key, source, value, defaults, locked) do
    cond do
      source in @locked_sources and key in locked ->
        {:drop, "#{key} is locked by the repository policy; the #{source} value is ignored"}

      source == :repo and key in @agent_keys ->
        {:drop, agent_warning(key, value, defaults)}

      true ->
        :keep
    end
  end

  defp agent_warning(key, value, defaults) do
    if value in defaults,
      do: nil,
      else: "#{key} is not read from the repository policy file; the value is ignored"
  end
end
