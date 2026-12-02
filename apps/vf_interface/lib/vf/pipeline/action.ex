defmodule Vf.Pipeline.Action do
  @moduledoc """
  Behaviour for a pipeline action: one implementation per state-changing command module.

  `mutation()` and `error()` are not yet defined, so they are `term()` here.
  `Vf.Pipeline.Cx` is owned by vf_pipeline and is referenced, not defined here.
  """

  @type mutation :: term()
  @type error :: term()
  @type rule :: term()
  @type step :: term()
  @type act_outcome ::
          :pass
          | {:blocked, rule()}
          | {:override, rule()}
          | :stopped
          | :aborted
          | {:error, step()}

  @callback name() :: String.t()
  @callback needs() :: :repo | :repo_optional | :no_repo
  @callback mutation() :: mutation() | nil
  @callback preflight(cx :: Vf.Pipeline.Cx.t()) :: {:ok, Vf.Pipeline.Cx.t()} | {:error, error()}
  @callback act(cx :: Vf.Pipeline.Cx.t()) ::
              {:ok, act_outcome(), Vf.Pipeline.Cx.t()} | {:error, error()}
end
