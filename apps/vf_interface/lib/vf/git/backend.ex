defmodule Vf.Git.Backend do
  @moduledoc """
  Behaviour for the git backend (vf_interface §4): the seam between the apps that read
  git and the implementations that run it.

  Implementations: `Vf.Git.Wrapper` in vf_git, the working backend, and a `cli` stub
  that refuses every call (`Vf.Git.CLI`, not built yet). Callers pass the repository
  handle (see `handle/2`) and the backend module, and never depend on an implementation.

  The module function `impl/1` is not part of this behaviour.
  """

  @type path :: Path.t()
  @typedoc "The environment the caller gives. Its PATH finds git (DR-I4)."
  @type env :: %{String.t() => String.t()}
  @typedoc "What every callback takes: the repository path and the environment."
  @type handle :: %{path: path(), env: env()}
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @typedoc "An opaque ref transaction, owned by the implementation (D-ref)."
  @type ref_tx :: term()

  @doc "Returns the handle of a repository: its working directory, and the environment that finds git."
  @spec handle(path(), env()) :: handle()
  def handle(path, env \\ %{}), do: %{path: path, env: env}

  @callback status(handle :: handle()) :: {:ok, term()} | {:error, term()}
  @callback root(handle :: handle()) :: {:ok, String.t()} | {:error, term()}
  @callback head(handle :: handle()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(handle :: handle(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(handle :: handle(), pattern :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(handle :: handle(), ref :: String.t(), file :: String.t()) ::
              {:ok, String.t()} | {:error, term()}
  @callback ref_tx(handle :: handle()) :: {:ok, ref_tx()} | {:error, term()}
  @callback ref_update(tx :: ref_tx(), reference :: String.t(), new :: String.t(), old :: :absent | String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_delete(tx :: ref_tx(), reference :: String.t(), old :: String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_commit(tx :: ref_tx(), message :: String.t()) :: :ok | {:error, term()}
  @callback notes_read(handle :: handle(), notes_ref :: String.t(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_list(handle :: handle(), notes_ref :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback patch_id(handle :: handle(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_add(handle :: handle(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) ::
              :ok | {:error, term()}
end
