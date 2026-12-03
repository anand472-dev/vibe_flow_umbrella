defmodule Vf.CLI.Add do
  @moduledoc """
  `vf add PATH...` as a pipeline action (`Vf.Pipeline.Action`). It stages the paths for the next
  commit through the repository's backend (`add/2`). It changes the index and nothing else.

  At least one path is required, and a path that git cannot stage is a failure of the run, with
  exit 2. Its mutation is `:add`, so the run records a trace and a `command` event.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Pipeline.Cx

  @usage "usage: add PATH..."

  @impl true
  def name, do: "add"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :add

  @impl true
  def preflight(%Cx{argv: ["add" | [_ | _]]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, @usage}}

  @impl true
  def act(%Cx{argv: ["add" | paths], repo: repo} = cx) do
    case repo.backend.add(repo.handle, paths) do
      :ok -> {:ok, :pass, cx}
      {:error, reason} -> {:error, {:failed, "git could not stage the paths: " <> describe(reason)}}
    end
  end

  defp describe({:failed, code, output}), do: "exit #{code}: #{String.trim(output)}"
  defp describe(reason), do: inspect(reason)
end
