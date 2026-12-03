defmodule Vf.CLI.FakeFlowBackend do
  @moduledoc """
  A backend for the overview tests. It delegates to `Vf.Git.Wrapper`, except for the calls
  named in the process value `:failing`, which return an error.
  """

  alias Vf.Git.Wrapper

  def root(handle), do: call(:root, fn -> Wrapper.root(handle) end)
  def head(handle), do: Wrapper.head(handle)
  def config_list(handle, pattern), do: call(:config_list, fn -> Wrapper.config_list(handle, pattern) end)
  def refs(handle, pattern), do: call(:refs, fn -> Wrapper.refs(handle, pattern) end)
  def worktrees(handle), do: call(:worktrees, fn -> Wrapper.worktrees(handle) end)

  defp call(operation, fun) do
    if operation in Process.get(:failing, []), do: {:error, :boom}, else: fun.()
  end
end
