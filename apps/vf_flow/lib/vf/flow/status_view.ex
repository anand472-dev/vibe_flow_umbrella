defmodule Vf.Flow.StatusView do
  @moduledoc """
  What `vf status` shows (C11): the base branches and the topic branches of the model, each with its
  type, its parent, the base it started from and its worktree. A column with no value shows `-`.

  The outside-vf section of the spec comes from the reconcile report (C10), which this build does not
  have, so it is not shown.
  """

  @headers ["BRANCH", "TYPE", "PARENT", "BASE", "WORKTREE"]

  defstruct branches: []

  @typedoc "One branch of the model, with the worktree relative to the repository root."
  @type entry :: %{
          name: String.t(),
          type: String.t(),
          parent: String.t() | nil,
          base: String.t() | nil,
          worktree: String.t() | nil
        }

  @type t :: %__MODULE__{branches: [entry()]}

  @doc "Returns the text of the view: a header line, then one line per branch, each column padded to its width."
  @spec render(t()) :: String.t()
  def render(%__MODULE__{branches: branches}) do
    table = [@headers | Enum.map(branches, &row/1)]

    widths =
      for column <- 0..(length(@headers) - 1) do
        table |> Enum.map(&String.length(Enum.at(&1, column))) |> Enum.max()
      end

    Enum.map_join(table, &line(&1, widths))
  end

  defp row(entry),
    do: [entry.name, entry.type, entry.parent || "-", entry.base || "-", entry.worktree || "-"]

  defp line(cells, widths) do
    cells
    |> Enum.zip(widths)
    |> Enum.map_join("  ", fn {cell, width} -> String.pad_trailing(cell, width) end)
    |> String.trim_trailing()
    |> Kernel.<>("\n")
  end
end
