defmodule Vf.Commit.Agent.RawOutput do
  @moduledoc "What an agent process produced, as `parse/1` receives it (vf_interface §7.2)."

  defstruct [:stdout, :stderr, :exit, :output_file]

  @type t :: %__MODULE__{
          stdout: String.t(),
          stderr: String.t(),
          exit: integer(),
          output_file: String.t() | nil
        }
end
