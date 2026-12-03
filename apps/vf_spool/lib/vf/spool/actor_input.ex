defmodule Vf.Spool.ActorInput do
  @moduledoc """
  What `Vf.Spool.detect/1` reads to decide the actor (C04): the explicit `--actor` value, the
  environment, and whether stdin is a terminal. The caller reads all of it. `detect/1` never reads
  the environment itself, so it is a pure function (I3).
  """

  defstruct [:flag, env: %{}, stdin_is_tty: false]

  @type t :: %__MODULE__{
          flag: String.t() | nil,
          env: %{String.t() => String.t()},
          stdin_is_tty: boolean()
        }
end
