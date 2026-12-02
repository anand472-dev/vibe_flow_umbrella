defmodule Vf.Config.Policy do
  @moduledoc """
  A resolved policy: the value of each key and the layer that supplied it.

  `values` holds a tagged value for every key that is in the policy, and `nil` for
  a key that is unset. `sources` names the layer of each key.
  """

  @type source :: :default | :user | :repo | :local | :dotenv | :runtime

  @type t :: %__MODULE__{
          values: %{String.t() => Vf.Config.Key.value()},
          sources: %{String.t() => source()}
        }

  defstruct values: %{}, sources: %{}
end
