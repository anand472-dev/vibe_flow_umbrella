defmodule Vf.Commit.Diff do
  @moduledoc """
  The staged diff of a commit: its changed files, with each file's status and line counts, and the
  diff text that the agent prompt carries (C19, step 2). It is read through `Vf.Git.Backend` only:
  `numstat/2` gives the counts, and `run/2` gives the status letters and the diff text. The index
  and the refs are not changed.

  Renames are off, so a rename is a delete and an add, as the numstat reader already assumes.
  """

  alias Vf.Commit.Agent.FileFact
  alias Vf.Git.{Backend, NumstatRow}

  defstruct files: [], diff: "", added: 0, deleted: 0

  @type t :: %__MODULE__{
          files: [FileFact.t()],
          diff: String.t(),
          added: non_neg_integer(),
          deleted: non_neg_integer()
        }

  @doc "Returns the staged diff of the repository `repo`, which holds the backend and its handle."
  @spec staged(%{backend: module(), handle: Backend.handle()}) ::
          {:ok, t()} | {:error, String.t()}
  def staged(%{backend: backend, handle: handle}) do
    with {:ok, rows} <- backend.numstat(handle, "--cached"),
         {:ok, statuses} <- statuses(backend, handle),
         {:ok, text} <- text(backend, handle, rows) do
      files = Enum.map(rows, &file_fact(&1, statuses))

      {:ok,
       %__MODULE__{
         files: files,
         diff: text,
         added: Enum.sum(Enum.map(files, & &1.added)),
         deleted: Enum.sum(Enum.map(files, & &1.deleted))
       }}
    else
      {:error, reason} -> {:error, describe(reason)}
    end
  end

  @doc "Whether the diff has no changed file, so there is nothing to commit."
  @spec empty?(t()) :: boolean()
  def empty?(%__MODULE__{files: files}), do: files == []

  @doc "Names a `Vf.Git.Error` or a backend refusal in words, for a refusal message."
  @spec describe(term()) :: String.t()
  def describe({:git, reason}), do: describe(reason)
  def describe({:failed, code, output}), do: "git exited #{code}: #{String.trim(output)}"
  def describe({:spawn, message}), do: message
  def describe(:interrupted), do: "git was interrupted"
  def describe({:parse, output}), do: "git printed what could not be read: #{String.trim(output)}"
  def describe({:not_available, message}), do: message

  def describe({:signing_failed, code, output}),
    do: "the commit was not signed: git exited #{code}: #{String.trim(output)}"

  def describe(reason), do: inspect(reason)

  # The status letter of each path, from `--name-status`. The output is NUL-separated, so a path is
  # never quoted: a letter, then the path.
  defp statuses(backend, handle) do
    args = ["diff", "--cached", "--no-renames", "--name-status", "-z"]

    case backend.run(handle, args) do
      {:ok, %{status: 0, stdout: output}} ->
        pairs =
          output
          |> String.split("\0", trim: true)
          |> Enum.chunk_every(2)
          |> Map.new(fn [letter, path] -> {path, letter} end)

        {:ok, pairs}

      {:ok, %{status: code, stderr: stderr}} ->
        {:error, {:failed, code, stderr}}

      {:error, _reason} = error ->
        error
    end
  end

  defp text(_backend, _handle, []), do: {:ok, ""}

  defp text(backend, handle, _rows) do
    args = ["diff", "--cached", "--no-renames", "--no-color", "--no-ext-diff", "--no-textconv"]

    case backend.run(handle, args) do
      {:ok, %{status: 0, stdout: output}} -> {:ok, output}
      {:ok, %{status: code, stderr: stderr}} -> {:error, {:failed, code, stderr}}
      {:error, _reason} = error -> error
    end
  end

  # A binary file has no line counts, so it counts as 0 lines. A path with no status letter is a modify.
  defp file_fact(%NumstatRow{} = row, statuses) do
    %FileFact{
      path: row.path,
      added: row.added || 0,
      deleted: row.deleted || 0,
      status: status(Map.get(statuses, row.path, "M"))
    }
  end

  defp status("A"), do: :added
  defp status("D"), do: :deleted
  defp status(_letter), do: :modified
end
