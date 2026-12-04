defmodule Vf.CLI.Doctor.Forge do
  @moduledoc """
  The forge checks of `vf doctor` (design §5.5). They run for the forge of the repository's
  `origin` remote, under the forge policy. A remote that is not a forge, or whose host no flavour
  names, has none.
  """

  alias Vf.CLI.Doctor.Tools
  alias Vf.Config
  alias Vf.Config.Loaded
  alias Vf.Forge
  alias Vf.Forge.{Registry, Wrapper}

  @doc "The forge checks for the repository at `location`. Nothing is checked without a loaded policy."
  @spec checks(Path.t() | nil | :broken, Loaded.t() | nil, map(), keyword()) :: [
          Vf.CLI.Doctor.check()
        ]
  def checks(location, %Loaded{policy: policy}, env, opts) when is_binary(location) do
    hint = hint(policy)

    with {:ok, url} <-
           Wrapper.remote_url(%{path: location, remote: "origin", hint: hint, env: env}),
         {:ok, flavour} when is_atom(flavour) <- Forge.detect(url, hint),
         {:ok, repo} <- Forge.parse_remote(url) do
      forge_lines(repo, flavour, policy, env, opts)
    else
      _not_a_forge -> []
    end
  end

  def checks(_location, _loaded, _env, _opts), do: []

  # The policy's `forge.flavour` is validated at load, so it always names a flavour.
  defp hint(policy) do
    case Config.value(policy, "forge.flavour") do
      {:str, name} ->
        {:ok, flavour} = Forge.flavour_from_name(name)
        flavour

      nil ->
        nil
    end
  end

  defp forge_lines(repo, flavour, policy, env, opts) do
    registry = Keyword.get(opts, :registry, Registry.with_defaults())
    token_env = token_env(policy)

    case Registry.lookup(registry, flavour) do
      {:error, _unsupported} ->
        [{:warn, "forge #{repo.host}: no #{flavour} adapter is registered; not checked"}]

      {:ok, adapter} ->
        adapter_lines(adapter, repo, flavour, policy, env, token_env, opts)
    end
  end

  # The adapter's open is local: it makes no request. A stub refuses it, so a stub is
  # recognised here, and every other check of this forge is skipped (D-doctor-stub).
  defp adapter_lines(adapter, repo, flavour, policy, env, token_env, opts) do
    case adapter.open(repo, :api, token_value(env, token_env), token_env: token_env) do
      {:error, {:not_available, _message}} ->
        [
          {:warn,
           "forge #{repo.host}: the #{flavour} adapter is not built in this build; not checked"}
        ]

      {:error, {_kind, message}} ->
        [{:fail, "forge #{repo.host}: #{message}"}]

      {:ok, {_adapter, state}} ->
        transport = Config.forge_transport(policy, "doctor")

        transport_lines(transport, adapter, repo, token_env, env) ++
          probe_lines(adapter, state, repo, token_env, env, opts)
    end
  end

  defp transport_lines(:cli, adapter, repo, _token_env, env), do: cli_lines(adapter, repo, env)

  defp transport_lines(:api, _adapter, repo, token_env, env),
    do: token_lines(repo, token_env, env)

  defp transport_lines(:wrapper, _adapter, _repo, _token_env, _env), do: []

  # The forge CLI is on PATH, and at least its minimum version. Missing or old is a WARN in
  # this build (design §5.1, D-doctor-cli).
  defp cli_lines(adapter, repo, env) do
    {binary, minimum} = adapter.cli()

    case Tools.on_path(binary, env) do
      nil ->
        [
          {:warn,
           "forge #{repo.host}: #{binary} is not on PATH; install #{binary} #{minimum} or later"}
        ]

      path ->
        {status, text} =
          Tools.version_check(binary, path, ~r/(\d+\.\d+(?:\.\d+)?)/, minimum,
            older: :warn,
            unreadable: :warn
          )

        [{status, "forge #{repo.host}: #{text}"}]
    end
  end

  defp token_lines(repo, token_env, env) do
    case token_value(env, token_env) do
      nil ->
        [{:fail, "#{token_env} is not set; the api transport for #{repo.host} needs a token"}]

      _token ->
        [{:pass, "#{token_env} is set for #{repo.host}"}]
    end
  end

  # The auth probe runs only with --probe, and only when a token is set (DR-I2, §5.5 step 6).
  defp probe_lines(adapter, state, repo, token_env, env, opts) do
    case {Keyword.get(opts, :probe, false), token_value(env, token_env)} do
      {true, token} when is_binary(token) -> probe_result(adapter, state, repo, token_env, token)
      _no_probe -> []
    end
  end

  # The token is never printed: a refusal names the variable, and any other failure carries the
  # adapter's message, which holds no token (DR-I3).
  defp probe_result(adapter, state, repo, token_env, token) do
    case adapter.auth_probe(state, token) do
      :ok ->
        [{:pass, "forge #{repo.host} accepts the token (auth probe)"}]

      {:error, {:auth, _message}} ->
        [{:fail, "forge #{repo.host} refused the token in #{token_env}"}]

      {:error, {:not_available, _message}} ->
        [{:warn, "forge #{repo.host}: the auth probe is not built in this build"}]

      {:error, {_kind, message}} ->
        [{:fail, "forge #{repo.host} probe failed: #{message}"}]
    end
  end

  defp token_env(policy) do
    {:str, name} = Config.value(policy, "forge.token_env")
    name
  end

  defp token_value(env, name) do
    case Map.get(env, name) do
      value when is_binary(value) and value != "" -> value
      _unset -> nil
    end
  end
end
