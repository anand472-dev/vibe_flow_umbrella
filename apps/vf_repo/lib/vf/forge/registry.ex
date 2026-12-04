defmodule Vf.Forge.Registry do
  @moduledoc """
  The registry of forge adapters (vf_interface §5.3). It finds the adapter for the flavour
  that a remote is detected as, and asks that adapter to open a handle.

  `with_defaults/0` is empty. The adapters are registered by the CLI app. The policy's
  `forge.flavour` value is the hint, set with `put_hint/2`, and it applies to detection.
  A remote with no adapter for its flavour is `{:error, {:unsupported, _}}` (F-I2).
  """

  alias Vf.Forge

  defstruct adapters: [], hint: nil

  @type t :: %__MODULE__{adapters: [module()], hint: Forge.hint()}

  @doc "Returns an empty registry."
  @spec with_defaults() :: t()
  def with_defaults, do: %__MODULE__{}

  @doc "Sets the flavour hint, from the `forge.flavour` policy value."
  @spec put_hint(t(), Forge.hint()) :: t()
  def put_hint(%__MODULE__{} = registry, hint)
      when hint in [nil, :gitea, :forgejo, :github, :gitlab] do
    %{registry | hint: hint}
  end

  @doc "Adds an adapter, in registration order. Registering the same adapter twice changes nothing."
  @spec register(t(), module()) :: t()
  def register(%__MODULE__{adapters: adapters} = registry, adapter) when is_atom(adapter) do
    if adapter in adapters, do: registry, else: %{registry | adapters: adapters ++ [adapter]}
  end

  @doc """
  Opens a handle on the forge of a remote: parses the remote, detects its flavour with the
  hint, and asks the adapter for that flavour to open the handle. `token` is the value the caller
  read from its variable, and `options` are passed on to the adapter (`:token_env`).
  """
  @spec open(t(), String.t(), Forge.transport(), String.t() | nil, keyword()) ::
          {:ok, Forge.handle()} | {:error, Forge.forge_error()}
  def open(%__MODULE__{} = registry, remote_url, transport, token, options \\ []) do
    with {:ok, forge_repo} <- Forge.parse_remote(remote_url),
         {:ok, flavour} <- Forge.detect(remote_url, registry.hint),
         {:ok, adapter} <- lookup(registry, flavour) do
      adapter.open(forge_repo, transport, token, options)
    end
  end

  @doc "Returns the adapter registered for a flavour, or `{:error, {:unsupported, _}}` when there is none."
  @spec lookup(t(), Forge.flavour()) :: {:ok, module()} | {:error, Forge.forge_error()}
  def lookup(%__MODULE__{adapters: adapters}, flavour) do
    case Enum.find(adapters, &(&1.flavour() == flavour)) do
      nil -> {:error, {:unsupported, "no adapter is registered for #{describe(flavour)}"}}
      adapter -> {:ok, adapter}
    end
  end

  defp describe({:unknown, host}), do: "the host #{host}"
  defp describe(flavour), do: Atom.to_string(flavour)
end
