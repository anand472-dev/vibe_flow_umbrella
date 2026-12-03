defmodule Vf.CLI.FakeAgent do
  @moduledoc "A commit-message agent with an adapter, for the doctor tests: it runs `fakeagent`."

  alias Vf.Commit.Agent.CommandSpec

  @doc "The program the agent runs."
  @spec binary() :: String.t()
  def binary, do: "fakeagent"

  @doc "Builds a command, so the agent counts as built."
  @spec build(term()) :: CommandSpec.t()
  def build(_prompt), do: %CommandSpec{argv: ["fakeagent"], timeout: 1_000}
end
