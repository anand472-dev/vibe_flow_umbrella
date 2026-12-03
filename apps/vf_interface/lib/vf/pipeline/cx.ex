defmodule Vf.Pipeline.Cx do
  @moduledoc """
  The context of one pipeline run (vf_interface §9.2).

  `event_id` is a UUIDv7, minted once before `act` and never changed (P-I1). `repo`
  and `policy` are opaque terms here, because their types belong to their apps (D-cx).
  `argv` is the arguments the action was run with, the words after `vf` with the command name
  first. It is raw: the pipeline redacts it only in what it records, never in the context.
  """

  defstruct [:event_id, :repo, :policy, :actor, :env, argv: [], emitted: []]

  @type t :: %__MODULE__{
          event_id: String.t(),
          repo: term() | nil,
          policy: term(),
          actor: map(),
          env: map(),
          argv: [String.t()],
          emitted: [map()]
        }
end
