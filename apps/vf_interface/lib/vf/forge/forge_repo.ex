defmodule Vf.Forge.ForgeRepo do
  @moduledoc """
  A forge repository, as its remote URL names it (vf_interface §5.2).

  `port` is the explicit port of an http(s) remote. It is `nil` for an ssh or scp-like
  remote, and when the URL names no port. It comes from the remote URL only (F-I6).
  """

  defstruct [:host, :port, :owner, :name]

  @type t :: %__MODULE__{
          host: String.t(),
          port: non_neg_integer() | nil,
          owner: String.t(),
          name: String.t()
        }
end
