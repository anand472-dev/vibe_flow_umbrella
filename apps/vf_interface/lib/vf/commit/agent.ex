defmodule Vf.Commit.Agent do
  @moduledoc """
  Behaviour for a commit-message agent. An agent proposes a commit message only; it never changes the repository.
  The module functions `validate/2-3` and `known_agents/0` are not part of this behaviour.
  """

  @type message_style :: :conventional | :plain
  @type file_status :: :added | :modified | :deleted | :renamed
  @type agent_error ::
          {:unknown, String.t()}
          | :empty
          | {:malformed, String.t()}
          | {:too_long, limit :: pos_integer()}
          | {:exit, code :: integer(), stderr_tail :: String.t()}
          | {:not_found, binary :: String.t()}
          | {:timeout, after_ms :: non_neg_integer()}
          | {:io, String.t()}

  @callback name() :: String.t()
  @callback binary() :: String.t()
  @callback min_version() :: String.t() | nil
  @callback build(prompt :: Vf.Commit.Agent.Prompt.t()) :: Vf.Commit.Agent.CommandSpec.t()
  @callback parse(raw :: Vf.Commit.Agent.RawOutput.t()) ::
              {:ok, String.t()} | {:error, agent_error()}
  @callback needs_pty() :: boolean()
end
