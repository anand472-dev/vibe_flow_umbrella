defmodule Vf.CLI.Overview do
  @moduledoc """
  `vf overview`: the base branches and the topic branches of the flow, each with its parent
  and the worktree that has it checked out. It only reads.

  The flow model comes from the `gitflow.branch.*` keys (`type`, `parent`, `prefix`). A topic
  branch belongs to the topic type whose prefix its name starts with. The branches come from
  `refs`, and each worktree's branch from `head`. When the model cannot be read, the defaults
  of the flow apply (`master`, `dev` and the topic types), as the handover says. Any other
  failed git call is reported on stderr with exit 1.

  The backend is `Vf.Git.Wrapper` unless `backend:` is given, which the tests use to fail calls.
  """

  alias Vf.Git.{Backend, Wrapper}

  @key ~r/^gitflow\.branch\.(.+)\.(type|parent|prefix)$/

  @default_model %{
    bases: %{"master" => nil, "dev" => "master"},
    topic_types:
      for(type <- ~w(feature bugfix doc chore test ci nfr refactor), do: {"#{type}/", "dev"})
  }

  @doc "Runs `vf overview` in `cwd`. Returns the exit code, stdout and stderr."
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}, keyword()) ::
          {0 | 1 | 2, String.t(), String.t()}
  def run(args, cwd, env, opts \\ [])

  def run([], cwd, env, opts) do
    backend = Keyword.get(opts, :backend, Wrapper)
    handle = Backend.handle(cwd, env)

    case backend.root(handle) do
      {:ok, _root} -> list(backend, handle, env)
      {:error, _reason} -> {1, "", "vf overview: not inside a git repository\n"}
    end
  end

  def run(_args, _cwd, _env, _opts), do: {2, "", "vf overview: takes no arguments\n"}

  defp list(backend, handle, env) do
    with {:ok, model} <- model(backend, handle),
         {:ok, branches} <- branches(backend, handle),
         {:ok, worktrees} <- worktrees(backend, handle, env) do
      bases = for {name, parent} <- model.bases, name in branches, do: {name, parent}
      topics = topics(model, branches)

      {0, render(bases, topics, worktrees), ""}
    else
      {:error, message} -> {1, "", "vf overview: #{message}\n"}
    end
  end

  defp model(backend, handle) do
    case backend.config_list(handle, "^gitflow\\.branch\\.") do
      {:ok, entries} -> {:ok, parse_model(entries)}
      {:error, _reason} -> {:ok, @default_model}
    end
  end

  defp parse_model(entries) do
    types =
      Enum.reduce(entries, %{}, fn {key, value}, acc ->
        case Regex.run(@key, key) do
          [_key, name, field] -> Map.update(acc, name, %{field => value}, &Map.put(&1, field, value))
          nil -> acc
        end
      end)

    bases =
      for {name, %{"type" => "base"} = fields} <- types, into: %{}, do: {name, fields["parent"]}

    topic_types =
      for {_name, %{"type" => "topic", "prefix" => prefix} = fields} <- types,
          do: {prefix, fields["parent"]}

    %{bases: bases, topic_types: topic_types}
  end

  defp topics(model, branches) do
    branches
    |> Enum.map(&{&1, topic_parent(model, &1)})
    |> Enum.reject(fn {_name, parent} -> is_nil(parent) end)
  end

  defp branches(backend, handle) do
    case backend.refs(handle, "refs/heads/") do
      {:ok, refs} ->
        {:ok, Enum.map(refs, &String.replace_prefix(&1.name, "refs/heads/", ""))}

      {:error, reason} ->
        {:error, "git could not list the branches: #{inspect(reason)}"}
    end
  end

  defp worktrees(backend, handle, env) do
    case backend.worktrees(handle) do
      {:ok, paths} ->
        {:ok,
         for(
           path <- paths,
           {:ok, %{branch: branch}} <- [backend.head(Backend.handle(path, env))],
           branch != nil,
           into: %{},
           do: {branch, path}
         )}

      {:error, reason} ->
        {:error, "git could not list the worktrees: #{inspect(reason)}"}
    end
  end

  defp topic_parent(model, name) do
    case Enum.find(model.topic_types, fn {prefix, _parent} -> String.starts_with?(name, prefix) end) do
      {_prefix, parent} -> parent
      nil -> nil
    end
  end

  defp render(bases, topics, worktrees) do
    "bases\n" <> section(bases, worktrees) <> "topics\n" <> section(topics, worktrees)
  end

  defp section([], _worktrees), do: "  none\n"

  defp section(rows, worktrees) do
    width = rows |> Enum.map(fn {name, _parent} -> String.length(name) end) |> Enum.max()

    rows
    |> Enum.sort()
    |> Enum.map_join(fn {name, parent} ->
      path = Map.get(worktrees, name, "-")

      "  " <> String.pad_trailing(name, width + 2) <>
        "parent #{parent || "-"}  worktree #{path}\n"
    end)
  end
end
