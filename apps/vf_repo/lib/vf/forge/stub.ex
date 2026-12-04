defmodule Vf.Forge.Stub do
  @moduledoc """
  The stub of a forge adapter for this build (ADR-E11, IF-6). `use Vf.Forge.Stub, flavour: f`
  defines an adapter that refuses every call with `{:error, {:not_available, message}}`.

  `open/4` refuses, so a stub never makes a handle. Callbacks whose return type has no error
  are answered with values that are true for any build: the flavour, the refspec, and
  capabilities that are all false. `repo/1` has no error to return and no handle to read from,
  so it raises.
  """

  @doc """
  Defines the stub adapter in the module that uses it. `flavour` is the flavour it serves, and
  `cli` is the forge CLI it would use, as `{binary, minimum_version}`.
  """
  defmacro __using__(opts) do
    flavour = Keyword.fetch!(opts, :flavour)
    cli = Keyword.fetch!(opts, :cli)

    quote do
      @behaviour Vf.Forge
      @flavour unquote(flavour)
      @message "the #{@flavour} adapter is not built in this build"

      @doc "Returns the flavour this adapter serves (the adapter's plain contract)."
      @spec flavour() :: Vf.Forge.flavour()
      def flavour, do: @flavour

      @doc "Returns the forge CLI this adapter uses, and its minimum version (the adapter's plain contract)."
      @spec cli() :: {String.t(), String.t()}
      def cli, do: unquote(cli)

      @doc "Refuses the auth probe: the adapter is a stub in this build."
      @spec auth_probe(term(), String.t()) :: :ok | {:error, Vf.Forge.forge_error()}
      def auth_probe(_state, _token), do: {:error, {:not_available, @message}}

      @doc "Refuses to open a handle: the adapter is a stub in this build."
      @spec open(Vf.Forge.ForgeRepo.t(), Vf.Forge.transport(), String.t() | nil, keyword()) ::
              {:error, Vf.Forge.forge_error()}
      def open(_forge_repo, _transport, _token, _options),
        do: {:error, {:not_available, @message}}

      @doc "Returns the flavour this adapter serves."
      @impl true
      def flavour(_state), do: @flavour

      @doc "Raises: a stub never makes a handle, so there is no repository to read."
      @impl true
      def repo(_state), do: raise(@message <> ": no repository is read without a handle")

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def release_exists(_state, _tag), do: {:error, {:not_available, @message}}

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def release_by_tag(_state, _tag), do: {:error, {:not_available, @message}}

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def create_release(_state, _tag, _notes), do: {:error, {:not_available, @message}}

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def upload_asset(_state, _release, _name, _bytes), do: {:error, {:not_available, @message}}

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def protected_branches(_state), do: {:error, {:not_available, @message}}

      @doc "Returns the notes refspec, which is true for every build."
      @impl true
      def notes_fetch_refspec(_state), do: "+refs/notes/vibeflow:refs/notes/vibeflow"

      @doc "Returns every capability as false, which is true for this build."
      @impl true
      def capabilities(_state) do
        %Vf.Forge.Capabilities{releases: false, assets: false, protected_branches: false}
      end

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def create_pr(_state, _source, _target, _title), do: {:error, {:not_available, @message}}

      @doc "Refuses the call: the adapter is a stub in this build."
      @impl true
      def pr_state(_state, _pr), do: {:error, {:not_available, @message}}
    end
  end
end
