defmodule Vf.Git do
  @moduledoc """
  Plain functions about the git backends (vf_interface §4.2). They live in vf_git, not in
  `vf_interface`, because `vf_interface` depends on no app.
  """

  @doc "Returns the module that implements the backend named by `git.backend`."
  @spec impl(:wrapper | :cli) :: module()
  def impl(:wrapper), do: Vf.Git.Wrapper
  def impl(:cli), do: Vf.Git.CLI
end
