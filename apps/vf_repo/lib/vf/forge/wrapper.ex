defmodule Vf.Forge.Wrapper do
  @moduledoc """
  The wrapper transport of the forge access (design/vf_repo.md §4): the git-level forge
  calls, run through the vendored git wrapper in vf_git (ADR-E17).

  Its state is `%{path: path, remote: remote, hint: hint}`. The remote name defaults to
  `"origin"` at the caller. The functions return tagged results, and an adapter wraps them
  in its behaviour callbacks. Release, asset, review and merge calls are not here. The
  wrapper refuses them (`Vf.Forge.Access`).
  """

  alias Vf.Forge
  alias Vf.Forge.Capabilities
  alias Vf.Git.Backend
  alias Vf.Git.Wrapper, as: GitWrapper

  @notes_refspec "+refs/notes/vibeflow:refs/notes/vibeflow"

  @type state :: %{
          required(:path) => Path.t(),
          required(:remote) => String.t(),
          required(:hint) => Forge.hint(),
          optional(:env) => %{String.t() => String.t()}
        }

  @doc "Returns the refspec that fetches the forge's notes (vf_interface §5.1)."
  @spec notes_fetch_refspec(state()) :: String.t()
  def notes_fetch_refspec(_state), do: @notes_refspec

  @doc "Returns the URL of the remote, from its `remote.<name>.url` key."
  @spec remote_url(state()) :: {:ok, String.t()} | {:error, Forge.forge_error()}
  def remote_url(%{path: path, remote: remote} = state) do
    name = "remote.#{remote}.url"
    handle = Backend.handle(path, Map.get(state, :env, %{}))

    case GitWrapper.config_list(handle, "^" <> Regex.escape(name) <> "$") do
      {:ok, [{^name, url} | _]} -> {:ok, url}
      {:ok, _entries} -> {:error, {:usage, "no remote named #{remote} is configured"}}
      {:error, _reason} -> {:error, {:usage, "git config could not be read"}}
    end
  end

  @doc "Returns the repository that the remote names."
  @spec repo(state()) :: {:ok, Vf.Forge.ForgeRepo.t()} | {:error, Forge.forge_error()}
  def repo(state) do
    with {:ok, url} <- remote_url(state), do: Forge.parse_remote(url)
  end

  @doc "Returns the flavour of the remote, from its host and the policy hint."
  @spec flavour(state()) :: {:ok, Forge.flavour()} | {:error, Forge.forge_error()}
  def flavour(state) do
    with {:ok, url} <- remote_url(state), do: Forge.detect(url, state.hint)
  end

  @doc """
  Returns the capabilities of the forge. In this build every capability is false, so a
  caller that checks them takes the `unsupported` path (D-caps-off).
  """
  @spec capabilities(state()) :: Capabilities.t()
  def capabilities(_state) do
    %Capabilities{releases: false, assets: false, protected_branches: false}
  end
end
