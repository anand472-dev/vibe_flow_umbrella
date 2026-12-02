defmodule Vf.Pipeline.Cx do
  @moduledoc """
  The context of one pipeline run (vf_interface §9.2).

  `event_id` is a UUIDv7, minted once before `act` and never changed (P-I1). `repo`
  and `policy` are opaque terms here, because their types belong to their apps (D-cx).
  """

  defstruct [:event_id, :repo, :policy, :actor, :env, emitted: []]

  @type t :: %__MODULE__{
          event_id: String.t(),
          repo: term() | nil,
          policy: term(),
          actor: map(),
          env: map(),
          emitted: [map()]
        }
end
