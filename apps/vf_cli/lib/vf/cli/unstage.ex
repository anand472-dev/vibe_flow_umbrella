defmodule Vf.CLI.Unstage do
  @moduledoc """
  `vf unstage PATH...` as a pipeline action (`Vf.Pipeline.Action`). It takes the paths out of the
  index through the repository's backend (`unstage/2`). The working tree is not changed.

  At least one path is required, and a path that git cannot unstage is a failure of the run, with
  exit 2. Its mutation is `:unstage`, so the run records a trace and a `command` event.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Pipeline.Cx

  @usage "usage: unstage PATH..."

  @impl true
  def name, do: "unstage"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :unstage

  @impl true
  def preflight(%Cx{argv: ["unstage" | [_ | _]]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, @usage}}

  @impl true
  def act(%Cx{argv: ["unstage" | paths], repo: repo} = cx) do
    case repo.backend.unstage(repo.handle, paths) do
      :ok -> {:ok, :pass, cx}
      {:error, reason} -> {:error, {:failed, "git could not unstage the paths: " <> describe(reason)}}
    end
  end

  defp describe({:failed, code, output}), do: "exit #{code}: #{String.trim(output)}"
  defp describe(reason), do: inspect(reason)
end
