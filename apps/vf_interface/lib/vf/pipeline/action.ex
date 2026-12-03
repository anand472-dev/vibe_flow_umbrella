defmodule Vf.Pipeline.Action do
  @moduledoc """
  Behaviour for a pipeline action (vf_interface §9): one implementation for each
  state-changing command module. A read-only action returns `nil` from `mutation/0`. What the
  action prints on standard output is added to the context with `Vf.Pipeline.Cx.say/2`.

  `Vf.Pipeline.Cx` is defined in this app, because these callbacks name it. Not part of
  this behaviour: the run order of the pipeline, the `emit/3` and `emit_flow/3` functions
  that add events to the context, and the argument sanitising, which belong to the
  pipeline app (§9.2, §9.5).
  """

  alias Vf.Pipeline.Cx

  @type needs :: :repo | :repo_optional | :no_repo
  @typedoc "The kind of write, for example `:commit` or `:start`, or `nil` for a read-only action."
  @type mutation :: atom() | nil
  @typedoc "A rule id, for example `publish-failed` (§9.6)."
  @type rule :: String.t()
  @typedoc "The step that failed."
  @type step :: atom()
  @typedoc "A tag and a message."
  @type error :: {atom(), String.t()}
  @type act_outcome ::
          :pass
          | {:blocked, rule()}
          | {:override, rule()}
          | :stopped
          | :aborted
          | {:error, step()}

  @callback name() :: String.t()
  @callback needs() :: needs()
  @callback mutation() :: mutation()
  @callback preflight(cx :: Cx.t()) :: {:ok, Cx.t()} | {:error, error()}
  @callback act(cx :: Cx.t()) :: {:ok, act_outcome(), Cx.t()} | {:error, error()}
end
