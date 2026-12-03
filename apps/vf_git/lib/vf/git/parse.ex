defmodule Vf.Git.Parse do
  @moduledoc """
  Pure readers of the output of the planned git callbacks. They do no I/O: each reads one
  line or record of git's output into the struct that the callback returns.
  """

  alias Vf.Git.{NumstatRow, RefInfo, ReflogEntry}

  @doc "Reads one line of `for-each-ref` output: the ref name, a tab, and the object id."
  @spec ref_info(String.t()) :: RefInfo.t()
  def ref_info(line) do
    [name, oid] = String.split(line, "\t", parts: 2)
    %RefInfo{name: name, oid: oid}
  end

  @doc """
  Reads one entry of the vendored reflog parser. The parser splits a subject at its first
  `: `, so the two parts are joined again to give the whole subject.
  """
  @spec reflog_entry(Git.ReflogEntry.t()) :: ReflogEntry.t()
  def reflog_entry(entry) do
    %ReflogEntry{oid: entry.hash, selector: entry.selector, message: subject(entry)}
  end

  @doc "Reads the records of `git diff --numstat -z` output, each `added TAB deleted TAB path` and NUL-ended."
  @spec numstat_rows(String.t()) :: [NumstatRow.t()]
  def numstat_rows(output) do
    output
    |> String.split("\0", trim: true)
    |> Enum.map(&numstat_row/1)
  end

  defp subject(%{message: ""} = entry), do: entry.action
  defp subject(entry), do: entry.action <> ": " <> entry.message

  defp numstat_row(record) do
    [added, deleted, path] = String.split(record, "\t", parts: 3)
    %NumstatRow{path: path, added: count(added), deleted: count(deleted)}
  end

  # git prints "-" for the counts of a binary file.
  defp count("-"), do: nil
  defp count(number), do: String.to_integer(number)
end
