defmodule Vf.CLI.Completion do
  @moduledoc """
  `vf completion <bash|zsh|fish>` as a pipeline action (`Vf.Pipeline.Action`). It prints a script
  that completes the subcommand names after `vf`. The binary is `vf` alone (ADR-E12), so the script
  names no other binary.

  It needs no repository, and it changes nothing, so the run records nothing. The names are
  `Vf.CLI.Commands.names/0`.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.CLI.Commands
  alias Vf.CLI.Completion.Scripts
  alias Vf.Pipeline.Cx

  @shells ~w(bash zsh fish)

  @impl true
  def name, do: "completion"

  @impl true
  def needs, do: :no_repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["completion", shell]} = cx) when shell in @shells, do: {:ok, cx}

  def preflight(%Cx{argv: ["completion"]}),
    do: {:error, {:usage, "a shell is required: bash, zsh or fish"}}

  def preflight(%Cx{argv: ["completion", shell]}),
    do: {:error, {:usage, "unknown shell #{shell}: use bash, zsh or fish"}}

  def preflight(_cx), do: {:error, {:usage, "one shell is expected: bash, zsh or fish"}}

  @impl true
  def act(%Cx{argv: ["completion", shell]} = cx), do: {:ok, :pass, Cx.say(cx, script(shell))}

  defp script("bash"), do: Scripts.bash(Commands.names())
  defp script("zsh"), do: Scripts.zsh(Commands.names())
  defp script("fish"), do: Scripts.fish(Commands.names())
end
