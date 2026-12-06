defmodule Vf.CLI.Overview do
  @moduledoc """
  `vf overview`: the base branches and the topic branches of the flow, each with its parent
  and the worktree that has it checked out. After them come the repository's own sections: the
  `branch` checked out (or `detached`), the `changes` (staged, unstaged and untracked counts, or
  `clean`), and the `upstream` (the commits ahead and behind, or `no upstream`). It only reads.

  The flow model comes from the `gitflow.branch.*` keys (`type`, `parent`, `prefix`). A topic
  branch belongs to the topic type whose prefix its name starts with. The branches come from
  `refs`, and each worktree's branch from `head`. When the model cannot be read, the defaults
  of the flow apply (`master`, `dev` and the topic types). The repository
  sections come from `head`, `status`, `ref_tip` and `log_range`: a tracking name that does not
  resolve is no upstream. Any other failed git call is reported on stderr with exit 1.

  The backend is `Vf.Git.impl(:wrapper)` unless `backend:` is given, which the tests use to fail calls.
  """

  alias Vf.Git
  alias Vf.Git.Backend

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
    backend = Keyword.get(opts, :backend, Git.impl(:wrapper))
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
         {:ok, worktrees} <- worktrees(backend, handle, env),
         {:ok, repository} <- repository(backend, handle, branches) do
      bases = for {name, parent} <- model.bases, name in branches, do: {name, parent}
      topics = topics(model, branches)

      {0, render(bases, topics, worktrees) <> render_repository(repository), ""}
    else
      {:error, message} -> {1, "", "vf overview: #{message}\n"}
    end
  end

  # The repository's own sections: the checked-out branch, the changes and the upstream. A repository
  # with no branch has no commit, so its HEAD names no branch and cannot be read. It shows no
  # repository sections, as it did before they were added.
  defp repository(_backend, _handle, []), do: {:ok, nil}

  defp repository(backend, handle, _branches) do
    with {:ok, head} <- read("the branch", backend.head(handle)),
         {:ok, status} <- read("the changes", backend.status(handle)),
         {:ok, upstream} <- upstream(backend, handle, status.tracking) do
      {:ok,
       %{
         branch: head.branch || "detached",
         changes: changes(status.entries),
         upstream: upstream
       }}
    end
  end

  # No tracking name is no upstream. A name that does not resolve is a gone upstream, which has no
  # counts either.
  defp upstream(_backend, _handle, nil), do: {:ok, :none}

  defp upstream(backend, handle, tracking) do
    case backend.ref_tip(handle, tracking) do
      {:ok, tip} -> counts(backend, handle, tip)
      {:error, _reason} -> {:ok, :none}
    end
  end

  defp counts(backend, handle, upstream) do
    with {:ok, commit} <- read("HEAD", backend.ref_tip(handle, "HEAD")),
         {:ok, ahead} <-
           read("the commits ahead", backend.log_range(handle, [commit], [upstream])),
         {:ok, behind} <-
           read("the commits behind", backend.log_range(handle, [upstream], [commit])) do
      {:ok, {length(ahead), length(behind)}}
    end
  end

  # The index column of a porcelain entry is `?` for an untracked file, and the work-tree column is
  # `?` for the same file. A space in a column means no change in that column.
  defp changes(entries) do
    staged = Enum.count(entries, &(&1.index not in [" ", "?"]))
    unstaged = Enum.count(entries, &(&1.working_tree not in [" ", "?"]))
    untracked = Enum.count(entries, &(&1.index == "?"))

    if staged + unstaged + untracked == 0,
      do: "clean",
      else: "staged #{staged}, unstaged #{unstaged}, untracked #{untracked}"
  end

  defp read(_what, {:ok, value}), do: {:ok, value}

  defp read(what, {:error, reason}),
    do: {:error, "git could not read #{what}: #{inspect(reason)}"}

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
          [_key, name, field] ->
            Map.update(acc, name, %{field => value}, &Map.put(&1, field, value))

          nil ->
            acc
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
    case Enum.find(model.topic_types, fn {prefix, _parent} ->
           String.starts_with?(name, prefix)
         end) do
      {_prefix, parent} -> parent
      nil -> nil
    end
  end

  defp render(bases, topics, worktrees) do
    "bases\n" <> section(bases, worktrees) <> "topics\n" <> section(topics, worktrees)
  end

  defp render_repository(nil), do: ""

  defp render_repository(%{branch: branch, changes: changes, upstream: upstream}) do
    "branch\n  #{branch}\n" <>
      "changes\n  #{changes}\n" <>
      "upstream\n  #{upstream_text(upstream)}\n"
  end

  defp upstream_text(:none), do: "no upstream"
  defp upstream_text({ahead, behind}), do: "ahead #{ahead}, behind #{behind}"

  defp section([], _worktrees), do: "  none\n"

  defp section(rows, worktrees) do
    width = rows |> Enum.map(fn {name, _parent} -> String.length(name) end) |> Enum.max()

    rows
    |> Enum.sort()
    |> Enum.map_join(fn {name, parent} ->
      path = Map.get(worktrees, name, "-")

      "  " <>
        String.pad_trailing(name, width + 2) <>
        "parent #{parent || "-"}  worktree #{path}\n"
    end)
  end
end
