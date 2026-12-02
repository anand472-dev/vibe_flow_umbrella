defmodule Vf.Commit.Agent do
  @moduledoc """
  Behaviour for a commit-message agent (vf_interface §7). An agent proposes one commit
  message and never changes the repository.

  `build/1` and `parse/1` are pure (A-I1). The process that runs the agent belongs to the
  commit app, not to this behaviour (§7.1). Not part of this behaviour: `validate/2-3`,
  which the commit app owns (§7.4), and `known_agents/0`, which policy owns (§11.1).

  Known names: `claude`, `codex`, `agy`, `copilot` and `cursor`. In this build `claude`,
  `codex` and `agy` are stubs that exit 2, and `copilot` and `cursor` have no adapter.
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
