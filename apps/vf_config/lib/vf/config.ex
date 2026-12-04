defmodule Vf.Config do
  @moduledoc """
  Policy for a repository: the values that govern commands, release steps, commit
  messages, delivery sinks and forge access (design vf_config).

  A policy is resolved from built-in defaults, the user file, the repository policy
  file, the local `vf.*` git config, `.env` and the process environment, in that
  order of precedence. Every value is validated, and the result has a fingerprint.

  This module only delegates. Config never writes to a file.
  """

  alias Vf.Config.{Files, Fingerprint, Key, Loaded, Loader, Policy, SinkLoad, Sinks}
  alias Vf.Git

  @type source :: Policy.source()
  @type value :: Key.value()
  @type config_error ::
          {:precondition, String.t()}
          | {:invalid, key :: String.t(), reason :: String.t()}
          | {:unreadable, Path.t()}

  @doc """
  Resolves the policy of a repository (design §7). `repo_root` is `nil` outside a
  repository, and then only the defaults apply. Git is read through the backend that
  `Vf.Git.impl(:wrapper)` returns, because the policy that selects a backend is not loaded yet.
  """
  @spec load(Path.t() | nil, Path.t(), %{String.t() => String.t()}) ::
          {:ok, Loaded.t()} | {:error, config_error()}
  def load(repo_root, user_file, env),
    do: Loader.load(repo_root, user_file, env, Git.impl(:wrapper))

  @doc "Returns the namespace of a repository, from `.git/config` or the repository policy file."
  @spec namespace(Path.t(), %{String.t() => String.t()}) :: {:ok, String.t() | nil} | {:error, config_error()}
  def namespace(repo_root, env \\ %{}), do: Loader.namespace(repo_root, env, Git.impl(:wrapper))

  @doc """
  Returns the user file path (design A9). It is `$XDG_CONFIG_HOME/vibeflow.json` when
  `XDG_CONFIG_HOME` is set, and `~/.config/vibeflow.json` otherwise. This is the name vf
  writes. `load/3` and `sinks/1` also read the vf name in the same directory.
  """
  @spec user_file(%{String.t() => String.t()}) :: Path.t()
  def user_file(env), do: Files.user_file(env)

  @doc "Reads the sinks declared in the user file."
  @spec sinks(Path.t()) :: {:ok, SinkLoad.t()} | {:error, config_error()}
  def sinks(user_file), do: Sinks.load(user_file)

  @doc "Returns the fingerprint of a resolved policy (design §13)."
  @spec fingerprint(Policy.t()) :: String.t()
  def fingerprint(policy), do: Fingerprint.of(policy)

  @doc "Returns the sorted dotted keys present in a policy."
  @spec keys_in(Policy.t()) :: [String.t()]
  def keys_in(%Policy{values: values}), do: values |> Map.keys() |> Enum.sort()

  @doc "Returns the layer that supplied the value of a key. Keys with no layer are `:default`."
  @spec source_of(Policy.t(), String.t()) :: source()
  def source_of(%Policy{sources: sources}, key), do: Map.get(sources, key, :default)

  @doc """
  Returns the tagged value of a key in a policy, or `nil` when the key is unset. A key that is
  not in the policy is also `nil`.
  """
  @spec value(Policy.t(), String.t()) :: value()
  def value(%Policy{values: values}, key), do: Map.get(values, key)

  @doc """
  Returns the git backend for a command: `git.backend.<command>` when set, then
  `git.backend`, then `:wrapper` (invariant I6). `vf git` always uses `:wrapper`, whatever the keys
  say (C03).
  """
  @spec git_backend(Policy.t(), String.t()) :: :wrapper | :cli
  def git_backend(%Policy{}, "git"), do: :wrapper

  def git_backend(%Policy{values: values}, command) do
    case Map.get(values, "git.backend.#{command}") || Map.get(values, "git.backend") do
      {:str, "cli"} -> :cli
      _wrapper -> :wrapper
    end
  end

  @doc """
  Returns the forge transport for a command: `forge.transport.<command>` when set,
  then `forge.transport`, then `:wrapper`.
  """
  @spec forge_transport(Policy.t(), String.t()) :: :cli | :api | :wrapper
  def forge_transport(%Policy{values: values}, command) do
    case Map.get(values, "forge.transport.#{command}") || Map.get(values, "forge.transport") do
      {:str, "api"} -> :api
      {:str, "cli"} -> :cli
      _wrapper -> :wrapper
    end
  end
end
