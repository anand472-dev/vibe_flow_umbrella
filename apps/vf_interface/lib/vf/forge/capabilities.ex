defmodule Vf.Forge.Capabilities do
  @moduledoc """
  What a forge adapter can do (vf_interface §5.2). An unknown host has every capability
  false, so its release and asset calls return `{:error, {:unsupported, _}}` (F-I2).
  """

  defstruct [:releases, :assets, :protected_branches]

  @type t :: %__MODULE__{
          releases: boolean(),
          assets: boolean(),
          protected_branches: boolean()
        }
end
