defmodule Vf.Commit.Stub do
  @moduledoc """
  The stub of a commit-message agent for this build (ADR-E11, IF-6). `use Vf.Commit.Stub`
  with the options `name`, `binary` and `needs_pty` defines an agent that refuses every call
  it can fail with `{:error, {:not_available, message}}`, so the commit exits 2 (R2).

  `name/0`, `binary/0`, `min_version/0` and `needs_pty/0` return their values, because they
  have no error to return. `min_version/0` is nil until a version is verified.
  """

  @doc """
  Defines the stub agent in the module that uses it. `name`, `binary` and `needs_pty` are
  the agent's values.
  """
  defmacro __using__(opts) do
    name = Keyword.fetch!(opts, :name)
    binary = Keyword.fetch!(opts, :binary)
    needs_pty = Keyword.fetch!(opts, :needs_pty)

    quote do
      @behaviour Vf.Commit.Agent
      @message "the #{unquote(name)} agent is not built in this build"

      @doc "Returns the name the agent is known by in policy."
      @impl true
      def name, do: unquote(name)

      @doc "Returns the program the agent runs, for the doctor check."
      @impl true
      def binary, do: unquote(binary)

      @doc "Returns nil: no version of this agent is verified in this build."
      @impl true
      def min_version, do: nil

      @doc "Returns whether the agent needs a pseudo-terminal."
      @impl true
      def needs_pty, do: unquote(needs_pty)

      @doc "Refuses to build a command: the agent is a stub in this build."
      @impl true
      def build(_prompt), do: {:error, {:not_available, @message}}

      @doc "Refuses to parse output: the agent is a stub in this build."
      @impl true
      def parse(_raw), do: {:error, {:not_available, @message}}
    end
  end
end
