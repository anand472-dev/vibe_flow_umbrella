defmodule Vf.Commit.Argv do
  @moduledoc """
  The arguments of `vf commit`: `-m MESSAGE`, `-y` or `--yes`, in any order. Anything else is a usage
  error, and so is a `-m` whose message is blank. The message is kept as the person wrote it.
  """

  @usage "usage: vf commit [-m MESSAGE] [-y|--yes]"

  @typedoc "The parsed arguments: the human message (nil when there is none), and the review skip."
  @type options :: %{message: String.t() | nil, yes: boolean()}

  @doc "Parses the argv of the command, which starts with `commit`."
  @spec parse([String.t()]) :: {:ok, options()} | {:error, {:usage, String.t()}}
  def parse(["commit" | args]), do: scan(args, %{message: nil, yes: false})
  def parse(_argv), do: usage()

  defp scan([], options), do: {:ok, options}
  defp scan(["-y" | rest], options), do: scan(rest, %{options | yes: true})
  defp scan(["--yes" | rest], options), do: scan(rest, %{options | yes: true})

  defp scan(["-m", message | rest], options) do
    if String.trim(message) == "" do
      usage()
    else
      scan(rest, %{options | message: message})
    end
  end

  defp scan(_args, _options), do: usage()

  defp usage, do: {:error, {:usage, @usage}}
end
