defmodule Vf.Git.Errors do
  @moduledoc """
  Maps the error terms of the vendored git library, of `Vf.Exec` and of the output parsers to
  `Vf.Git.Error.t()`. The input is the term inside `{:error, _}`.
  """

  @doc "Returns the `Vf.Git.Error.t()` for an error term of a git call, a process or a parser."
  @spec from_git(term()) :: Vf.Git.Error.t()
  def from_git({output, code}) when is_binary(output) and is_integer(code), do: {:failed, code, output}
  def from_git({:spawn, message}), do: {:spawn, message}
  def from_git({:parse, output}), do: {:parse, output}
  def from_git(:timeout), do: :interrupted
end
