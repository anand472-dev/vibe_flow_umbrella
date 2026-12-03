defmodule Vf.CLI.Policy do
  @moduledoc """
  The shared parts of `vf policy`: the value text that `list` and `get` print, and the refusal of the
  forms that are not built.

  The reads are `Vf.CLI.Policy.List` ("policy list") and `Vf.CLI.Policy.Get` ("policy get"), which are
  pipeline actions, so each read is traced. `set`, `add` and `unset` are not built. The entry app
  refuses them, and nothing is opened or recorded, so `refuse/1` is not a pipeline action either.
  """

  @verbs_not_built ~w(set add unset)
  @usage "usage: list | get KEY"

  @doc """
  Returns the refusal of a `vf policy` form that is not built. `set`, `add` and `unset` are refused
  as not built yet. Any other form, such as a bare `vf policy`, is a usage error. Both exit 2.
  """
  @spec refuse([String.t()]) :: {2, String.t(), String.t()}
  def refuse(["policy", verb | _rest]) when verb in @verbs_not_built,
    do: {2, "", "vf policy: #{verb}: not built yet\n"}

  def refuse(_argv), do: {2, "", "vf policy: #{@usage}\n"}

  @doc "The text of a policy value, as `vf policy list` and `vf policy get` print it."
  @spec value_text(Vf.Config.Key.value()) :: String.t()
  def value_text(nil), do: "unset"
  def value_text({:bool, value}), do: to_string(value)
  def value_text({:int, value}), do: Integer.to_string(value)
  def value_text({:percent, value}), do: to_string(value)
  def value_text({:str, value}), do: value
  def value_text({:list, values}), do: inspect(values)
end
