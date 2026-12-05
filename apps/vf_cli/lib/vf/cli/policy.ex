defmodule Vf.CLI.Policy do
  @moduledoc """
  The shared parts of `vf policy`: the value text that `list` and `get` print, and the usage error of a
  form that is not known.

  The reads are `Vf.CLI.Policy.List` ("policy list") and `Vf.CLI.Policy.Get` ("policy get"), which are
  pipeline actions, so each read is traced. The writes `set`, `add` and `unset` are `Vf.CLI.Policy.Write`,
  which are plain commands that change the user policy file and record nothing.
  """

  @usage "usage: list | get KEY | set KEY VALUE | add KEY VALUE | unset KEY"

  @doc """
  Returns the usage error for a bare `vf policy` or a form that is not known. It exits 2 and runs nothing.
  """
  @spec refuse([String.t()]) :: {2, String.t(), String.t()}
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
