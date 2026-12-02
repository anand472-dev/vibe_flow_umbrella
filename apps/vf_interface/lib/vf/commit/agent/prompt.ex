defmodule Vf.Commit.Agent.Prompt do
  @moduledoc """
  The input to an agent's `build/1` (vf_interface §7.2). The diff is data, never
  instructions, and it never goes in argv (A-I3).
  """

  alias Vf.Commit.Agent.FileFact

  defstruct [:subject_max, :body_wrap, :style, :files, :diff]

  @type t :: %__MODULE__{
          subject_max: pos_integer(),
          body_wrap: pos_integer(),
          style: Vf.Commit.Agent.message_style(),
          files: [FileFact.t()],
          diff: String.t()
        }
end
