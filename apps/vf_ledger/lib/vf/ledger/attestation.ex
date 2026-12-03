defmodule Vf.Ledger.Attestation do
  @moduledoc """
  One attestation of a commit: one line of the note in `refs/notes/vibeflow` (C07). The fields
  are the frozen C07 API. Optional fields are `nil` when unset and are left out of the note.
  """

  alias Vf.Ledger.GateResult
  alias Vf.Schema.Actor

  defstruct [
    :v,
    :commit,
    :tree,
    :patch_id,
    :branch_instance,
    :actor,
    :gates,
    :event_id,
    :vf_version,
    :rebased_from,
    :remap_event,
    :content_changed,
    :tests
  ]

  @type t :: %__MODULE__{
          v: pos_integer(),
          commit: String.t(),
          tree: String.t(),
          patch_id: String.t() | nil,
          branch_instance: String.t() | nil,
          actor: Actor.t(),
          gates: GateResult.t(),
          event_id: String.t(),
          vf_version: String.t(),
          rebased_from: String.t() | nil,
          remap_event: String.t() | nil,
          content_changed: boolean() | nil,
          tests: String.t() | nil
        }
end
