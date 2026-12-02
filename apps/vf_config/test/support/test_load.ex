defmodule Vf.Config.TestLoad do
  @moduledoc "Loads a policy in tests, through the test-only git backend."

  alias Vf.Config.{Loader, TestRepo}

  @doc "Loads the policy of a repository, with no user file unless one is given."
  @spec load(Path.t() | nil, map(), Path.t() | nil) ::
          {:ok, Vf.Config.Loaded.t()} | {:error, Vf.Config.config_error()}
  def load(root, env \\ %{}, user_file \\ nil) do
    Loader.load(root, user_file || TestRepo.missing_user_file(), env, Vf.Git.Wrapper)
  end

  @doc "Loads a policy and returns the loaded result, failing the test if the load fails."
  @spec load!(Path.t() | nil, map(), Path.t() | nil) :: Vf.Config.Loaded.t()
  def load!(root, env \\ %{}, user_file \\ nil) do
    {:ok, loaded} = load(root, env, user_file)
    loaded
  end

  @doc "Returns the tagged value of a key in a loaded policy."
  @spec value(Vf.Config.Loaded.t(), String.t()) :: Vf.Config.Key.value()
  def value(%{policy: policy}, key), do: Map.get(policy.values, key)

  @doc "Returns the raw value of a key: the value without its tag."
  @spec raw(Vf.Config.Loaded.t(), String.t()) :: term()
  def raw(loaded, key) do
    case value(loaded, key) do
      nil -> nil
      {_tag, raw} -> raw
    end
  end
end
