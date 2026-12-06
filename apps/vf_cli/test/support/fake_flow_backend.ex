defmodule Vf.CLI.FakeFlowBackend do
  @moduledoc """
  A backend for the overview, worktree, status, tag, add and unstage tests. It delegates to
  `Vf.Git.Wrapper`, except for the calls named in the process value `:failing`, which return an error.
  """

  alias Vf.Git.Wrapper

  def add(handle, paths), do: call(:add, fn -> Wrapper.add(handle, paths) end)
  def unstage(handle, paths), do: call(:unstage, fn -> Wrapper.unstage(handle, paths) end)

  def root(handle), do: call(:root, fn -> Wrapper.root(handle) end)
  def head(handle), do: call(:head, fn -> Wrapper.head(handle) end)
  def status(handle), do: call(:status, fn -> Wrapper.status(handle) end)
  def ref_tip(handle, ref), do: call(:ref_tip, fn -> Wrapper.ref_tip(handle, ref) end)

  def log_range(handle, include, exclude),
    do: call(:log_range, fn -> Wrapper.log_range(handle, include, exclude) end)

  def config_list(handle, pattern),
    do: call(:config_list, fn -> Wrapper.config_list(handle, pattern) end)

  def refs(handle, pattern), do: call(:refs, fn -> Wrapper.refs(handle, pattern) end)

  def show_file(handle, ref, file),
    do: call(:show_file, fn -> Wrapper.show_file(handle, ref, file) end)

  def worktrees(handle), do: call(:worktrees, fn -> Wrapper.worktrees(handle) end)

  def tag_create(handle, tag, message),
    do: call(:tag_create, fn -> Wrapper.tag_create(handle, tag, message) end)

  defp call(operation, fun) do
    if operation in Process.get(:failing, []), do: {:error, :boom}, else: fun.()
  end
end
