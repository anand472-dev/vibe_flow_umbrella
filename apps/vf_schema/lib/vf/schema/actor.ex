defmodule Vf.Schema.Actor do
  @moduledoc """
  Who acted (design §7.1), as recorded on an envelope.

  This build produces `:human`, `:ci` and `:unknown` (ADR-0004). `:agent` and `:mixed` are kept
  for wire compatibility. `human` is a `user:<hash>` id (`Vf.Schema.human_id/2`), never a raw
  email. `detected_by` lists the signals seen, winner first, and is always written.

  Optional fields are `nil` when not measured, and are omitted on the wire. `false` is a
  measured value, so `interactive: false` is written.
  """

  defstruct [:kind, :human, :agent, :agent_session, :interactive, detected_by: []]

  @typedoc "What kind of actor this was."
  @type actor_kind :: :human | :agent | :mixed | :ci | :unknown

  @type t :: %__MODULE__{
          kind: actor_kind(),
          human: String.t() | nil,
          agent: String.t() | nil,
          agent_session: String.t() | nil,
          interactive: boolean() | nil,
          detected_by: [String.t()]
        }
end
