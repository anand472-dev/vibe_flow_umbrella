defmodule Vf.Config.SizeExclude do
  @moduledoc """
  The rule of `commit.size_exclude` (design §11). A file is excluded when a pattern
  matches its path, and the last matching pattern decides. A pattern that starts with
  `!` re-includes the file.
  """

  @doc "Returns true when the last pattern that matches `path` excludes it."
  @spec excluded?([String.t()], String.t()) :: boolean()
  def excluded?(patterns, path) do
    Enum.reduce(patterns, false, fn
      "!" <> pattern, excluded -> if matches?(pattern, path), do: false, else: excluded
      pattern, excluded -> if matches?(pattern, path), do: true, else: excluded
    end)
  end

  defp matches?(pattern, path), do: Regex.match?(Regex.compile!(pattern), path)
end
