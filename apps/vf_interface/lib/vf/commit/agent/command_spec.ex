defmodule Vf.Commit.Agent.CommandSpec do
  @moduledoc """
  The command an agent runs, as `build/1` returns it (vf_interface §7.2). The commit
  app's runner starts it through the process runner. The timeout is in milliseconds.
  """

  defstruct [:argv, :stdin, :output_file, :timeout]

  @type t :: %__MODULE__{
          argv: [String.t()],
          stdin: String.t() | nil,
          output_file: Path.t() | nil,
          timeout: pos_integer()
        }
end
