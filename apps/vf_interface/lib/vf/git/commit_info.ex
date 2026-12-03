defmodule Vf.Git.CommitInfo do
  @moduledoc "A commit in a range, as `Vf.Git.Backend.log_range/3` returns it."

  @type t :: %__MODULE__{oid: String.t(), subject: String.t()}
  defstruct [:oid, :subject]
end
