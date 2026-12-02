defmodule Vf.Forge do
  @moduledoc """
  Behaviour for a forge adapter. Each adapter (Gitea, Forgejo, GitHub, GitLab) implements these callbacks for its state.

  `protected_branches/1` is optional (V2). The module functions `detect/2` and
  `parse_remote/1` are not part of this behaviour.
  """

  @type flavour :: :gitea | :forgejo | :github | :gitlab | {:unknown, host :: String.t()}
  @type transport :: :cli | :api
  @type secret_source :: {:env_var, name :: String.t()} | {:keychain, name :: String.t()}
  @type forge_error ::
          {:auth | :unsupported | :usage | :transport | :not_available, message :: String.t()}
  @type release_ref :: map()
  @type handle :: {adapter :: module(), state :: term()}

  @callback flavour(state :: term()) :: flavour()
  @callback repo(state :: term()) :: Vf.Forge.ForgeRepo.t()
  @callback release_exists(state :: term(), tag :: String.t()) ::
              {:ok, boolean()} | {:error, forge_error()}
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
  @callback capabilities(state :: term()) :: Vf.Forge.Capabilities.t()

  @optional_callbacks protected_branches: 1
end
