defmodule Vf.Flow.FlowError do
  @moduledoc """
  The error of a flow verb (C11). It is a tagged tuple, the shape `Vf.Pipeline.Action` takes, so the
  pipeline prints its message and maps it to an exit code:

    * `{:usage, message}`: an argument or a name is not valid, or a worktree could not be moved
      (D11). The pipeline exits 2.
    * `{:refused, message}`: the repository is in a state that the verb does not change, such as an
      unmerged topic, a branch that exists, or a model that is not initialized. The pipeline exits 2.
    * `{:failed, message}`: a git call failed. The pipeline exits 2.

  A message names the rule and its limit. It never advises a raw git command (NFR-5).
  """

  @typedoc "The kind of failure."
  @type tag :: :usage | :refused | :failed

  @type t :: {tag(), String.t()}

  @doc "Returns the error of a bad argument or name."
  @spec usage(String.t()) :: t()
  def usage(message), do: {:usage, message}

  @doc "Returns the error of a state that the verb does not change."
  @spec refused(String.t()) :: t()
  def refused(message), do: {:refused, message}

  @doc """
  Returns the error of a git call that failed. `context` says what the call was for, and `reason`
  is the error the backend returned.
  """
  @spec failed(String.t(), term()) :: t()
  def failed(context, reason), do: {:failed, "#{context}: #{describe(reason)}"}

  defp describe({:failed, code, output}), do: "exit #{code}: #{String.trim(output)}"
  defp describe({:spawn, message}), do: message
  defp describe({:parse, output}), do: "unreadable output: #{String.trim(output)}"
  defp describe(:interrupted), do: "interrupted"
  defp describe(reason), do: inspect(reason)
end
