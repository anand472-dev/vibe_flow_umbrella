defmodule Vf.Ledger.Staged do
  @moduledoc """
  A note staged at a temporary ref (C07, F-10). `ref` is `refs/notes/vf-tmp/<event_id>`, and
  `commit` is the notes commit it holds. `old` is the `refs/notes/vibeflow` value that commit
  builds on, or nil when the ledger had no notes yet. `Vf.Ledger.write_in_tx/3` lands a staged
  note, and `Vf.Ledger.discard/2` removes one that did not land.
  """

  defstruct [:ref, :commit, :old]

  @type t :: %__MODULE__{ref: String.t(), commit: String.t(), old: String.t() | nil}
end
