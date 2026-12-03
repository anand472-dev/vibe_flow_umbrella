defmodule Vf.CLI.Policy.Get do
  @moduledoc """
  `vf policy get KEY` as a pipeline action (`Vf.Pipeline.Action`). It prints the value of a key and
  the layer that supplied it, as `value (layer)`, from the policy that the run loaded (`cx.policy`).

  Its name is "policy get", so the run is traced. It only reads, so its mutation is nil. A key that
  is not a policy key is refused at preflight, with exit 2.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.CLI.Policy
  alias Vf.Config
  alias Vf.Config.Key
  alias Vf.Pipeline.Cx

  @impl true
  def name, do: "policy get"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["policy", "get", key]} = cx) do
    case Key.lookup(key) do
      {:ok, _spec} -> {:ok, cx}
      :error -> {:error, {:usage, "unknown key #{key}"}}
    end
  end

  def preflight(_cx), do: {:error, {:usage, "usage: get KEY"}}

  @impl true
  def act(%Cx{argv: ["policy", "get", key], policy: policy} = cx) do
    line = "#{Policy.value_text(Config.value(policy, key))} (#{Config.source_of(policy, key)})\n"
    {:ok, :pass, Cx.say(cx, line)}
  end
end
