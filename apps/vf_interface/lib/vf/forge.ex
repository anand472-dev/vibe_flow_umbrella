defmodule Vf.Forge do
  @moduledoc """
  Behaviour for a forge adapter (vf_interface §5). An adapter serves one flavour and
  implements these callbacks for its state, over both transports.

  Only `protected_branches/1` is optional, and it is planned for a later version. The
  forge never merges: `create_pr/4` opens a review request, `pr_state/2` reports its
  state, and vf integrates locally (D-integrate-local, D-pr-approval).

  Not part of this behaviour: `detect/2` and `parse_remote/1`, which are plain functions
  of the forge app, the adapter registry, and the `flavour/0` and `open/3` contract that
  each adapter exports.

  Implementations: one adapter per forge flavour. In this build each is a stub that
  returns `{:error, {:not_available, _}}`.
  """

  alias Vf.Forge.{Capabilities, ForgeRepo}

  @type flavour :: :gitea | :forgejo | :github | :gitlab | {:unknown, host :: String.t()}
  @type transport :: :cli | :api
  @type secret_source :: {:env_var, name :: String.t()} | {:keychain, name :: String.t()}
  @type forge_error ::
          {:auth | :unsupported | :usage | :transport | :not_available, message :: String.t()}
  @typedoc "A release, as the forge reports it (D-release-ref)."
  @type release_ref :: %{id: term(), tag: String.t()}
  @typedoc "A review request from a topic branch into its integration target (D-pr-ref)."
  @type pr_ref :: %{id: term(), source: String.t(), target: String.t()}
  @type pr_state :: :open | :approved | :changes_requested | :closed
  @type handle :: {adapter :: module(), state :: term()}

  @callback flavour(state :: term()) :: flavour()
  @callback repo(state :: term()) :: ForgeRepo.t()
  @callback release_exists(state :: term(), tag :: String.t()) ::
              {:ok, boolean()} | {:error, forge_error()}
  @callback release_by_tag(state :: term(), tag :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback create_release(state :: term(), tag :: String.t(), notes :: String.t()) ::
              {:ok, release_ref()} | {:error, forge_error()}
  @callback upload_asset(
              state :: term(),
              release :: release_ref(),
              name :: String.t(),
              bytes :: Enumerable.t()
            ) :: {:ok, :ok} | {:error, forge_error()}
  @callback protected_branches(state :: term()) ::
              {:ok, [String.t()]} | {:error, forge_error()}
  @callback notes_fetch_refspec(state :: term()) :: String.t()
  @callback capabilities(state :: term()) :: Capabilities.t()
  @callback create_pr(
              state :: term(),
              source :: String.t(),
              target :: String.t(),
              title :: String.t()
            ) :: {:ok, pr_ref()} | {:error, forge_error()}
  @callback pr_state(state :: term(), pr :: pr_ref()) ::
              {:ok, pr_state()} | {:error, forge_error()}

  @optional_callbacks protected_branches: 1
end
