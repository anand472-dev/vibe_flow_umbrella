defmodule Vf.CLI.Tag do
  @moduledoc """
  `vf tag --check` as a pipeline action (`Vf.Pipeline.Action`). It checks the Mix umbrella, and it
  never creates or moves a tag, so its mutation is nil. It runs four checks, and prints one line for
  each: `PASS` or `FAIL`, the name of the check, and its detail.

    * `versions`: every app has a plain version (a literal `x.y.z`) in its `mix.exs`.
    * `dependencies`: a path or umbrella dependency that names a version agrees with the version
      of that app.
    * `lock`: `mix.lock` can be read, and it has one version per package.
    * `tags`: each `<app>-v<version>` tag names the version that the `mix.exs` of its app has at
      the tagged commit.

  The manifests and `mix.lock` are read from disk under the repository root. The tags come from
  `refs`, and a tagged manifest from `show_file`, through the backend of the run.

  When every check passes the action passes, and the run exits 0. When one fails, the action is
  blocked, and the run exits 1. The pipeline prints the output of an action that ran, whatever its
  exit code, so the report with its `FAIL` lines is on standard output either way.

  `vf tag` with no argument creates the tags, as `Vf.CLI.Tag.Create`. That action runs the checks
  of this module first, through `checks/2`, `outcome/1` and `failures/1`. Any argument other than
  `--check` is refused with exit 2 by `refuse/1`, before the pipeline runs, so nothing is opened or
  recorded. A repository that is not a Mix umbrella is also exit 2.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.CLI.Tag.Manifest
  alias Vf.Pipeline.Cx

  @plain ~r/^\d+\.\d+\.\d+$/
  @usage "usage: tag [--check]"

  @typedoc "An app of the umbrella: its directory, its app name, its version literal and its dependencies."
  @type member :: %{
          dir: String.t(),
          app: String.t(),
          version: String.t() | nil,
          deps: [Manifest.dep()]
        }

  @typedoc "A check: its name, its failures (none when it passed), and its detail when it passes."
  @type check :: {String.t(), [String.t()], String.t()}

  @doc """
  Returns the refusal of `vf tag` with anything other than none or `--check`, exit 2. It is answered by
  the entry app, so no spool opens and no pipeline runs.
  """
  @spec refuse([String.t()]) :: {2, String.t(), String.t()}
  def refuse(_argv), do: {2, "", "vf tag: #{@usage}\n"}

  @impl true
  def name, do: "tag"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["tag", "--check"]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, @usage}}

  @impl true
  def act(%Cx{repo: repo} = cx) do
    case members(repo.root) do
      [] ->
        {:error, {:usage, "not a Mix umbrella"}}

      members ->
        checks = checks(repo, members)
        {:ok, outcome(checks), Enum.reduce(Enum.map(checks, &report/1), cx, &Cx.say(&2, &1))}
    end
  end

  @doc "Runs the four checks on the `members` of the umbrella at `repo`, in the order of the report."
  @spec checks(Vf.Pipeline.Repo.t(), [member()]) :: [check()]
  def checks(%{root: root, handle: handle, backend: backend}, members) do
    {tagged, tag_failures} = tags(backend, handle, members)

    [
      {"versions", versions(members), "all apps have a plain version in their mix.exs"},
      {"dependencies", dependencies(members), "path dependencies agree with the versions"},
      {"lock", lock(root), "mix.lock has one version per package"},
      {"tags", tag_failures, tags_ok(tagged)}
    ]
  end

  @doc "`:pass` when no check failed, otherwise the block that stops the action."
  @spec outcome([check()]) :: :pass | {:blocked, String.t()}
  def outcome(checks) do
    if Enum.all?(checks, fn {_name, failures, _ok} -> failures == [] end),
      do: :pass,
      else: {:blocked, "tag-check-failed"}
  end

  @doc "The `FAIL` line of each check that failed, in order. It is `[]` when every check passed."
  @spec failures([check()]) :: [String.t()]
  def failures(checks) do
    for {_name, [_ | _], _ok} = check <- checks, do: report(check)
  end

  @doc """
  The apps of the umbrella at `root`: the directories of `apps/` that have a `mix.exs`, in name order.
  The root needs a `mix.exs` too, and without it the result is `[]`, which is not a Mix umbrella.
  """
  @spec members(Path.t()) :: [member()]
  def members(root) do
    apps = Path.join(root, "apps")

    dirs =
      case File.ls(apps) do
        {:ok, names} -> Enum.sort(names)
        {:error, _reason} -> []
      end

    if File.regular?(Path.join(root, "mix.exs")),
      do: Enum.flat_map(dirs, &member(apps, &1)),
      else: []
  end

  defp member(apps, dir) do
    path = Path.join([apps, dir, "mix.exs"])
    if File.regular?(path), do: [read_member(dir, path)], else: []
  end

  defp read_member(dir, path) do
    case read(path, &Manifest.project/1) do
      {:ok, project} ->
        %{dir: dir, app: project.app || dir, version: project.version, deps: project.deps}

      :error ->
        %{dir: dir, app: dir, version: nil, deps: []}
    end
  end

  defp versions(members) do
    for member <- members,
        not plain?(member.version),
        do: "apps/#{member.dir}/mix.exs has no plain version"
  end

  defp dependencies(members) do
    versions = Map.new(members, &{&1.app, &1.version})

    for member <- members,
        dep <- member.deps,
        dep.local and dep.version != nil and Map.has_key?(versions, dep.name) and
          dep.version != versions[dep.name],
        do:
          "#{member.app} depends on #{dep.name} at #{dep.version}, but #{dep.name} is #{versions[dep.name]}"
  end

  defp lock(root) do
    case read(Path.join(root, "mix.lock"), &Manifest.lock/1) do
      {:ok, entries} -> conflicts(entries)
      :error -> ["mix.lock cannot be read or parsed"]
    end
  end

  defp conflicts(entries) do
    entries
    |> Enum.group_by(fn {name, _version} -> name end, fn {_name, version} -> version end)
    |> Enum.sort()
    |> Enum.flat_map(fn {name, versions} ->
      case Enum.uniq(versions) do
        [_one] -> []
        several -> ["#{name} is locked at #{Enum.join(several, ", ")}"]
      end
    end)
  end

  # Each tag that names an app of the umbrella is checked. The other tags are not this umbrella's.
  defp tags(backend, handle, members) do
    case backend.refs(handle, "refs/tags/") do
      {:ok, refs} ->
        results =
          refs
          |> Enum.map(&tag_of(&1.name, members))
          |> Enum.reject(&is_nil/1)
          |> Enum.map(fn {name, member, version} ->
            tag_check(backend, handle, name, member, version)
          end)

        {length(results), for({:error, message} <- results, do: message)}

      {:error, reason} ->
        {0, ["git could not read the tags: #{inspect(reason)}"]}
    end
  end

  # The tag `<app>-v<version>` of a member, as `{ref, member, version}`, or nil.
  defp tag_of("refs/tags/" <> name, members) do
    Enum.find_value(members, fn member ->
      prefix = member.app <> "-v"

      if String.starts_with?(name, prefix),
        do: {"refs/tags/" <> name, member, String.replace_prefix(name, prefix, "")}
    end)
  end

  defp tag_check(backend, handle, ref, member, version) do
    path = "apps/#{member.dir}/mix.exs"
    name = String.replace_prefix(ref, "refs/tags/", "")

    case backend.show_file(handle, ref, path) do
      {:ok, text} -> tagged_version(text, name, path, version)
      {:error, _reason} -> {:error, "#{name}: #{path} cannot be read at the tag"}
    end
  end

  defp tagged_version(text, name, path, version) do
    case Manifest.project(text) do
      {:ok, %{version: ^version}} ->
        :ok

      {:ok, %{version: other}} ->
        {:error, "#{name} names #{version}, but #{path} at the tag says #{other || "no version"}"}

      :error ->
        {:error, "#{name}: #{path} at the tag does not parse"}
    end
  end

  defp tags_ok(0), do: "no tag to check"
  defp tags_ok(count), do: "#{count} tag(s) match their apps"

  # Reads a file and applies `parse` to its text. A file that cannot be read is :error.
  defp read(path, parse) do
    case File.read(path) do
      {:ok, text} -> parse.(text)
      {:error, _reason} -> :error
    end
  end

  defp plain?(version), do: is_binary(version) and Regex.match?(@plain, version)

  defp report({name, [], ok}), do: "PASS #{name}: #{ok}\n"
  defp report({name, failures, _ok}), do: "FAIL #{name}: #{Enum.join(failures, "; ")}\n"
end
