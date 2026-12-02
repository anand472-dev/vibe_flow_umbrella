defmodule Vf.Config.Loaded do
  @moduledoc "The result of a load: the resolved policy and the warnings that the load raised."

  @type t :: %__MODULE__{policy: Vf.Config.Policy.t(), warnings: [String.t()]}

  defstruct [:policy, warnings: []]
end
