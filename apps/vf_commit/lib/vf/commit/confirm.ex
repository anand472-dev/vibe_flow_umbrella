defmodule Vf.Commit.Confirm do
  @moduledoc """
  The `confirm` function of the commit action (C19): it asks the person a yes-or-no question and
  returns the answer. On a terminal it prints the question on standard error and reads a line from
  standard input. With no terminal on standard input it is a function that always answers no, so a
  run that cannot ask never sends a diff or commits an agent's message (C19, non-interactive rules).
  """

  @doc "Returns the confirm function of this run: the terminal prompt, or one that always says no."
  @spec terminal() :: (String.t() -> boolean())
  def terminal do
    if interactive?(), do: &ask/1, else: fn _question -> false end
  end

  @doc "Whether a line the person typed answers yes: `y` or `yes`, in any case, after trimming."
  @spec answer?(String.t() | term()) :: boolean()
  def answer?(line) when is_binary(line), do: String.downcase(String.trim(line)) in ["y", "yes"]
  def answer?(_end_of_input), do: false

  # coveralls-ignore-start
  # The terminal is the one part that needs a person, so it is not run by the tests.
  defp interactive?, do: Keyword.get(:io.getopts(:standard_io), :echo, false) == true

  defp ask(question) do
    IO.write(:stderr, question <> " [y/N] ")
    answer?(IO.gets(:stdio, ""))
  end

  # coveralls-ignore-stop
end
