defmodule Vf.Git.NumstatRow do
  @moduledoc """
  One changed path of a diff, as `Vf.Git.Backend.numstat/2` returns it. `added` and `deleted`
  are line counts. Both are `nil` for a binary file, which git does not count.
  """

  @type t :: %__MODULE__{
          path: String.t(),
          added: non_neg_integer() | nil,
          deleted: non_neg_integer() | nil
        }
  defstruct [:path, :added, :deleted]
end
