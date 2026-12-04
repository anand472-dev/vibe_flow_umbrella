defmodule Vf.Forge.Access do
  @moduledoc """
  The diverting function of the forge access (design/vf_repo.md §2).

  `divert/4` decides which transport a forge call uses, from the transport that the caller
  resolved for the command, and then runs that transport's handler. The resolution itself
  is vf_config's `forge_transport/2`, which applies the command key, then the global key,
  then `wrapper`. divert never reads configuration, so there is one rule and one place for it.

  A call the transport cannot make is `{:error, {:not_available, _}}`. Nothing falls back to
  another transport (vf_interface §5.5, R2).
  """

  @type transport :: :cli | :api | :wrapper

  @typedoc "Operations that the wrapper transport can run: the git-level calls (§4)."
  @type git_level :: :notes_fetch_refspec | :flavour | :repo | :capabilities

  @type operation ::
          git_level()
          | :release_exists
          | :release_by_tag
          | :create_release
          | :upload_asset
          | :protected_branches
          | :create_pr
          | :pr_state

  @git_level [:notes_fetch_refspec, :flavour, :repo, :capabilities]

  @doc """
  Runs an operation of a forge call on the transport the command resolves to.

  `transport_for` maps a command name to its transport. `handlers` holds one zero-argument
  function per transport the adapter implements, under the keys `:api` and `:wrapper`.
  """
  @spec divert(String.t(), (String.t() -> transport()), operation(), %{
          optional(transport()) => (-> term())
        }) :: term()
  def divert(command, transport_for, operation, handlers)
      when is_binary(command) and is_function(transport_for, 1) and is_atom(operation) do
    case transport_for.(command) do
      :wrapper when operation in @git_level -> run(handlers, :wrapper, operation)
      :wrapper -> refused(command, operation)
      :api -> run(handlers, :api, operation)
      :cli -> {:error, {:not_available, "the cli transport is not built in this build"}}
    end
  end

  @doc "Returns true when an operation is one of the git-level calls the wrapper transport runs."
  @spec git_level?(operation()) :: boolean()
  def git_level?(operation), do: operation in @git_level

  defp run(handlers, transport, operation) do
    case Map.fetch(handlers, transport) do
      {:ok, handler} -> handler.()
      :error -> {:error, {:not_available, "no #{transport} implementation for #{operation}"}}
    end
  end

  defp refused(command, operation) do
    {:error,
     {:not_available,
      "#{operation} needs the api or cli transport: the wrapper runs git-level calls only; " <>
        "set forge.transport.#{command} to api or cli"}}
  end
end
