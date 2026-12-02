defmodule Vf.Commit.Agent.FileFact do
  @moduledoc "One changed file of the diff, as the agent prompt describes it (vf_interface §7.2)."

  defstruct [:path, :added, :deleted, :status]

  @type t :: %__MODULE__{
          path: String.t(),
          added: non_neg_integer(),
          deleted: non_neg_integer(),
          status: Vf.Commit.Agent.file_status()
        }
end
