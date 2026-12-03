defmodule Vf.CLI.Policy.List do
  @moduledoc """
  `vf policy list` as a pipeline action (`Vf.Pipeline.Action`). It prints each policy key and its
  effective value, one per line, from the policy that the run loaded (`cx.policy`).

  Its name is "policy list", so the run is traced. It only reads, so its mutation is nil.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.CLI.Policy
  alias Vf.Config
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "policy list"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["policy", "list"]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, "takes no arguments"}}

  @impl true
  def act(%Cx{policy: policy} = cx) do
    keys = Config.keys_in(policy)
    width = keys |> Enum.map(&String.length/1) |> Enum.max()

    lines =
      Enum.map(keys, fn key ->
        String.pad_trailing(key, width + 2) <>
          Policy.value_text(Config.value(policy, key)) <> "\n"
      end)

    {:ok, :pass, Enum.reduce(lines, cx, &Cx.say(&2, &1))}
  end
end
