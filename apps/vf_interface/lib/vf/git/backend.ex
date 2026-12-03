defmodule Vf.Git.Backend do
  @moduledoc """
  Behaviour for the git backend (vf_interface §4): the seam between the apps that read
  git and the implementations that run it.

  Implementations: `Vf.Git.Wrapper` in vf_git, the working backend, and a `cli` stub
  that refuses every call (`Vf.Git.CLI`, not built yet). Callers pass the repository
  path and the backend module, and never depend on an implementation.

  The module function `impl/1` is not part of this behaviour.
  """

  @type path :: Path.t()
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}
  @typedoc "An opaque ref transaction, owned by the implementation (D-ref)."
  @type ref_tx :: term()

  @callback status(path :: path()) :: {:ok, term()} | {:error, term()}
  @callback root(path :: path()) :: {:ok, String.t()} | {:error, term()}
  @callback head(path :: path()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(path :: path(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(path :: path(), pattern :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(path :: path(), ref :: String.t(), file :: String.t()) ::
              {:ok, String.t()} | {:error, term()}
  @callback ref_tx(path :: path()) :: {:ok, ref_tx()} | {:error, term()}
  @callback ref_update(tx :: ref_tx(), reference :: String.t(), new :: String.t(), old :: :absent | String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_delete(tx :: ref_tx(), reference :: String.t(), old :: String.t()) ::
              {:ok, ref_tx()} | {:error, term()}
  @callback ref_commit(tx :: ref_tx(), message :: String.t()) :: :ok | {:error, term()}
  @callback notes_read(path :: path(), notes_ref :: String.t(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_list(path :: path(), notes_ref :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback patch_id(path :: path(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_add(path :: path(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) ::
              :ok | {:error, term()}
end
