defmodule Vf.CLI.Worktree do
  @moduledoc """
  `vf worktree` as a pipeline action (`Vf.Pipeline.Action`): each worktree of the repository, one
  line each, with the branch it has checked out (`detached` when it has none). It only reads, so its
  mutation is nil.

  The paths come from `worktrees`, and each branch from `head`. A worktree whose directory is gone
  (listed by git but not pruned) is shown as `missing`, and the list still succeeds. A failed branch
  read of a directory that is there is an error of the run, so it exits 2.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Git.Backend
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "worktree"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["worktree"]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, "takes no arguments"}}

  @impl true
  def act(%Cx{repo: %{handle: handle, backend: backend}} = cx) do
    with {:ok, paths} <- fetch("the worktrees", backend.worktrees(handle)),
         {:ok, rows} <- rows(backend, handle.env, paths) do
      {:ok, :pass, Enum.reduce(render(rows), cx, &Cx.say(&2, &1))}
    else
      {:error, message} -> {:error, {:git, message}}
    end
  end

  defp rows(backend, env, paths) do
    results = Enum.map(paths, &label(backend, env, &1))

    case Enum.find(results, &match?({:error, _message}, &1)) do
      nil -> {:ok, Enum.map(results, fn {:ok, row} -> row end)}
      error -> error
    end
  end

  defp label(backend, env, path) do
    if File.dir?(path) do
      case fetch("the branch of #{path}", backend.head(Backend.handle(path, env))) do
        {:ok, %{branch: branch}} -> {:ok, {path, branch || "detached"}}
        {:error, _message} = error -> error
      end
    else
      {:ok, {path, "missing"}}
    end
  end

  # One line for each row, with the paths padded to the widest one.
  defp render(rows) do
    width = rows |> Enum.map(fn {path, _branch} -> String.length(path) end) |> Enum.max()

    Enum.map(rows, fn {path, branch} -> "#{String.pad_trailing(path, width + 2)}#{branch}\n" end)
  end

  defp fetch(_what, {:ok, value}), do: {:ok, value}

  defp fetch(what, {:error, reason}),
    do: {:error, "git could not read #{what}: #{inspect(reason)}"}
end
