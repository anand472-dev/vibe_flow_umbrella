defmodule Vf.Git.Backend do
  @moduledoc """
  Behaviour for the git backend: the seam between vf_git's implementations and the apps that read git.
  Implementations: `Vf.Git.Wrapper` (vf_git, the working backend) and `Vf.Git.CLI` (a stub that refuses every call).

  The repository-based callbacks planned for a later build are not defined here.
  The module function `impl/1` is not part of this behaviour.
  """

  @type path :: Path.t()
  @type head :: %{branch: String.t() | nil, linked?: boolean(), rebasing?: boolean()}

  @callback status(path :: path()) :: {:ok, term()} | {:error, term()}
  @callback root(path :: path()) :: {:ok, String.t()} | {:error, term()}
  @callback head(path :: path()) :: {:ok, head()} | {:error, term()}
  @callback ref_tip(path :: path(), ref :: String.t()) :: {:ok, String.t()} | {:error, term()}
  @callback config_list(path :: path(), pattern :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback show_file(path :: path(), ref :: String.t(), file :: String.t()) ::
              {:ok, String.t()} | {:error, term()}
  @callback ref_tx(path :: path()) :: {:ok, term()} | {:error, term()}
  @callback notes_read(path :: path(), notes_ref :: String.t(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_list(path :: path(), notes_ref :: String.t()) ::
              {:ok, [{String.t(), String.t()}]} | {:error, term()}
  @callback patch_id(path :: path(), commit :: String.t()) ::
              {:ok, String.t() | nil} | {:error, term()}
  @callback notes_add(path :: path(), notes_ref :: String.t(), commit :: String.t(), text :: String.t()) ::
              :ok | {:error, term()}
end
