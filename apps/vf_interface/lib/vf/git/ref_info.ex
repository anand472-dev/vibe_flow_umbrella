defmodule Vf.Git.RefInfo do
  @moduledoc "A ref and the object it points to, as `Vf.Git.Backend.refs/2` returns it."

  @type t :: %__MODULE__{name: String.t(), oid: String.t()}
  defstruct [:name, :oid]
end
