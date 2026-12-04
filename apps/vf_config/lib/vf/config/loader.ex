defmodule Vf.Config.Loader do
  @moduledoc """
  The load algorithm (design §7). It reads each layer, validates every value, and
  hands the layers to `Vf.Config.Layer`. Git is read through the backend it is given,
  so this module depends only on the `Vf.Git.Backend` behaviour.
  """

  alias Vf.Config.{Document, Dotenv, Files, Flow, GitSource, Key, Layer, Loaded, Runtime}
  alias Vf.Git.Backend

  @doc """
  Loads the policy of a repository. A `nil` root means no repository: only the
  defaults apply, and no file or git value is read.
  """
  @spec load(Path.t() | nil, Path.t(), %{String.t() => String.t()}, module()) ::
          {:ok, Loaded.t()} | {:error, Vf.Config.config_error()}
  def load(repo_root, user_file, env, backend) do
    with {:ok, namespace, repo} <- namespace_and_repo(repo_root, env, backend),
         {:ok, user} <- user_pairs(user_file, namespace),
         {:ok, local} <- local_pairs(repo_root, env, backend),
         {:ok, dotenv} <- dotenv_vars(repo_root),
         {:ok, locked} <- locked_keys(repo) do
      sources = [
        {:user, user, :file},
        {:repo, repo_pairs(repo), :file},
        {:local, local, :text},
        {:dotenv, Runtime.pairs(dotenv, namespace), :text},
        {:runtime, Runtime.pairs(env, namespace), :text}
      ]

      build(sources, dotenv, locked)
    end
  end

  @doc """
  Returns the namespace of a repository (design §4): `vf.namespace` in `.git/config`,
  or the `namespace` key of the repository policy file. `nil` when neither sets it.
  """
  @spec namespace(Path.t(), map(), module()) :: {:ok, String.t() | nil} | {:error, Vf.Config.config_error()}
  def namespace(repo_root, env, backend) do
    with {:ok, namespace, _repo} <- namespace_and_repo(repo_root, env, backend) do
      {:ok, namespace}
    end
  end

  defp build(sources, dotenv, locked) do
    # A key names its branch, so a branch named by any layer takes its class defaults.
    keys = for {_source, pairs, _mode} <- sources, {key, _value} <- pairs, do: key
    defaults = Key.static_defaults() ++ Flow.default_pairs(Flow.branches(keys))

    sources =
      [{:default, defaults, :file} | sources]
      |> Enum.map(fn {source, pairs, mode} -> {source, reject_declarations(pairs), mode} end)

    with {:ok, layers, warnings} <- validate_sources(sources, dotenv) do
      {policy, resolve_warnings} = Layer.resolve(layers, locked)
      {:ok, %Loaded{policy: policy, warnings: warnings ++ resolve_warnings}}
    end
  end

  # A declaration only names a branch. Its fields come from the defaults above.
  defp reject_declarations(pairs) do
    Enum.reject(pairs, fn {key, value} -> is_map(value) and Flow.declaration?(key) end)
  end

  defp validate_sources(sources, dotenv) do
    sources
    |> Enum.reduce_while({:ok, [], []}, fn {source, pairs, mode}, {:ok, layers, warnings} ->
      case validate_pairs(pairs, source, mode, dotenv) do
        {:ok, values, new_warnings} ->
          {:cont, {:ok, [{source, values} | layers], warnings ++ new_warnings}}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
    |> layers_in_rank_order()
  end

  defp layers_in_rank_order({:ok, layers, warnings}), do: {:ok, Enum.reverse(layers), warnings}
  defp layers_in_rank_order({:error, _reason} = error), do: error

  defp validate_pairs(pairs, source, mode, dotenv) do
    result =
      Enum.reduce_while(pairs, {:ok, %{}, []}, fn {key, raw}, {:ok, values, warnings} ->
        case entry(key, raw, source, mode, dotenv) do
          {:value, value} -> {:cont, {:ok, Map.put(values, key, value), warnings}}
          {:warning, message} -> {:cont, {:ok, values, [message | warnings]}}
          :skip -> {:cont, {:ok, values, warnings}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)

    case result do
      {:ok, values, warnings} -> {:ok, values, Enum.reverse(warnings)}
      {:error, _reason} = error -> error
    end
  end

  defp entry(key, raw, source, mode, dotenv) do
    case Key.lookup(key) do
      {:ok, spec} -> typed(spec, key, raw, mode, dotenv)
      :error -> unknown(key, source)
    end
  end

  # `env:KEY` in a policy file reads `.env` only (design §9, I8).
  defp typed(spec, key, "env:" <> ref, :file, dotenv) do
    case Map.fetch(dotenv, ref) do
      {:ok, text} -> typed(spec, key, text, :text, dotenv)
      :error -> {:warning, "#{key} refers to env:#{ref}, which is not set in .env; the reference is ignored"}
    end
  end

  defp typed(spec, key, text, :text, _dotenv) do
    case Key.from_string(spec, text) do
      {:ok, raw} -> validated(spec, key, raw)
      {:error, reason} -> {:error, {:invalid, key, reason}}
    end
  end

  defp typed(spec, key, raw, :file, _dotenv), do: validated(spec, key, raw)

  defp validated(spec, key, raw) do
    case Key.validate(spec, raw) do
      {:ok, value} -> {:value, value}
      {:error, reason} -> {:error, {:invalid, key, reason}}
    end
  end

  # publish and integrate keys are refused in every layer: no setting may select their transport.
  # Runtime and `.env` names are read only when they match; others are not policy.
  defp unknown(key, source) do
    cond do
      Key.api_only?(key) ->
        {:error, {:invalid, key, "unknown key: vf publish and vf integrate always use the api transport"}}

      source in [:dotenv, :runtime] ->
        :skip

      true ->
        {:warning, "unknown key #{key} in the #{describe(source)} is ignored"}
    end
  end

  defp describe(:user), do: "user policy file"
  defp describe(:repo), do: "repository policy file"
  defp describe(:local), do: "git config"

  defp namespace_and_repo(nil, _env, _backend), do: {:ok, nil, nil}

  defp namespace_and_repo(root, env, backend) do
    handle = Backend.handle(root, env)

    with {:ok, git_namespace} <- GitSource.namespace_setting(backend, handle),
         {:ok, repo} <- GitSource.repo_policy(backend, handle),
         {:ok, namespace} <- resolve_namespace(git_namespace, repo) do
      {:ok, namespace, repo}
    end
  end

  defp resolve_namespace(git_namespace, repo) do
    file_namespace = if repo, do: Map.get(repo.json, "namespace"), else: nil

    with {:ok, git_namespace} <- check_namespace(git_namespace),
         {:ok, file_namespace} <- check_namespace(file_namespace) do
      cond do
        git_namespace == nil -> {:ok, file_namespace}
        file_namespace in [nil, git_namespace] -> {:ok, git_namespace}
        true -> namespace_conflict(git_namespace, file_namespace)
      end
    end
  end

  defp check_namespace(nil), do: {:ok, nil}

  defp check_namespace(name) when is_binary(name) do
    if Regex.match?(~r/^[a-z][a-z0-9]*$/, name),
      do: {:ok, name},
      else: invalid_namespace()
  end

  defp check_namespace(_other), do: invalid_namespace()

  defp invalid_namespace, do: {:error, {:invalid, "vf.namespace", "must match ^[a-z][a-z0-9]*$"}}

  defp namespace_conflict(git_namespace, file_namespace) do
    {:error,
     {:precondition,
      "vf.namespace is #{git_namespace} in .git/config and #{file_namespace} in the repository policy file"}}
  end

  defp user_pairs(_user_file, nil), do: {:ok, []}

  defp user_pairs(user_file, namespace) do
    with {:ok, document} <- Files.read_user(user_file) do
      case document && Map.get(document, namespace) do
        nil -> {:ok, []}
        %{} = object -> {:ok, Document.pairs(object, ["sinks"])}
        _other -> {:error, {:invalid, user_file, "the #{namespace} object must be a JSON object"}}
      end
    end
  end

  defp local_pairs(nil, _env, _backend), do: {:ok, []}
  defp local_pairs(root, env, backend), do: GitSource.local_pairs(backend, Backend.handle(root, env))

  defp dotenv_vars(nil), do: {:ok, %{}}
  defp dotenv_vars(root), do: Dotenv.load(root)

  defp repo_pairs(nil), do: []
  defp repo_pairs(%{json: json}), do: Document.pairs(json, ["namespace", "locked"])

  defp locked_keys(nil), do: {:ok, []}

  defp locked_keys(%{json: json}) do
    case Map.get(json, "locked", []) do
      list when is_list(list) -> locked_list(list)
      _other -> invalid_locked()
    end
  end

  defp locked_list(list) do
    if Enum.all?(list, &is_binary/1), do: {:ok, list}, else: invalid_locked()
  end

  defp invalid_locked, do: {:error, {:invalid, "locked", "expected a list of policy key names"}}
end
