defmodule Vf.Git.ReflogEntry do
  @moduledoc """
  One entry of a reference's reflog, as `Vf.Git.Backend.reflog/3` returns it. `selector` is
  the entry's name, such as `HEAD@{0}`, and `message` is its whole subject, such as
  `commit: add the file`.
  """

  @type t :: %__MODULE__{oid: String.t(), selector: String.t(), message: String.t()}
  defstruct [:oid, :selector, :message]
end
