defmodule Vf.Flow.LogView do
  @moduledoc """
  What `vf log` shows (C11, FB-12): the commits of a topic branch that its base does not have, newest
  first. Each commit has a mark: `✓` when the ledger holds an attestation for it (C07), and `·` when
  it holds none. `render/1` gives the text, with a header that names the branch and its base.
  """

  defstruct [:branch, :base, entries: []]

  @typedoc "One commit, with its mark and its short id."
  @type entry :: %{mark: String.t(), oid: String.t(), subject: String.t()}

  @type t :: %__MODULE__{branch: String.t(), base: String.t(), entries: [entry()]}

  @doc "Returns the text of the view."
  @spec render(t()) :: String.t()
  def render(%__MODULE__{branch: branch, base: base, entries: entries}) do
    header = "#{branch} against #{base}\n"

    Enum.reduce(
      entries,
      header,
      &(&2 <> "#{&1.mark} #{String.slice(&1.oid, 0, 7)} #{&1.subject}\n")
    )
  end
end
