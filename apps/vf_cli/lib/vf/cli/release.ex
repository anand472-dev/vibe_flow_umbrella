defmodule Vf.CLI.Release do
  @moduledoc """
  `vf release next`: prints the bump and the version that the entries under `## Unreleased` in
  `CHANGELOG.md` give. The entries come from `Vf.Changelog.unreleased_entries/1`, the bump from
  `Vf.Changelog.release_bump/1`, and the version from the `version` literal of the root `mix.exs`,
  read as `Vf.CLI.Tag.Manifest.project/1` reads it. `Vf.Changelog.next_version/2` applies the bump.

  The command only reads. It opens no spool, runs no pipeline and writes nothing, so it is a plain
  function that returns `{exit, stdout, stderr}`. It answers `bump: <major|minor|patch>` and
  `next: <version>`, or `no unreleased entries` when there is none. Outside a git repository it
  exits 1, as `vf overview` does. A changelog that cannot be read or parsed, or a `mix.exs` without
  a literal `x.y.z` version, exits 2 with the reason on stderr.
  """

  alias Vf.Changelog
  alias Vf.CLI.Tag.Manifest
  alias Vf.Git.{Backend, Wrapper}

  @usage "usage: vf release next\n"

  @doc "Runs `vf release` with the arguments `args` in `cwd`. Returns the exit code, stdout and stderr."
  @spec run([String.t()], Path.t(), %{String.t() => String.t()}) ::
          {0 | 1 | 2, String.t(), String.t()}
  def run(["next"], cwd, env) do
    case Wrapper.root(Backend.handle(cwd, env)) do
      {:ok, root} -> next(root)
      {:error, _reason} -> {1, "", "vf release: not inside a git repository\n"}
    end
  end

  def run(_args, _cwd, _env), do: {2, "", @usage}

  defp next(root) do
    case Changelog.unreleased_entries(Path.join(root, "CHANGELOG.md")) do
      {:ok, []} -> {0, "no unreleased entries\n", ""}
      {:ok, entries} -> bump_and_next(entries, root)
      {:error, reason} -> {2, "", "vf release: CHANGELOG.md: #{reason}\n"}
    end
  end

  defp bump_and_next(entries, root) do
    case current(root) do
      {:ok, version} ->
        bump = Changelog.release_bump(entries)
        {0, "bump: #{bump}\nnext: #{format(Changelog.next_version(version, bump))}\n", ""}

      {:error, reason} ->
        {2, "", "vf release: mix.exs: #{reason}\n"}
    end
  end

  # The version of the root mix.exs, as a {major, minor, patch} tuple. A version that is not a
  # literal x.y.z is :no_version, and a file that cannot be read gives its posix reason.
  defp current(root) do
    with {:ok, text} <- File.read(Path.join(root, "mix.exs")),
         {:ok, %{version: version}} when is_binary(version) <- Manifest.project(text),
         {:ok, %Version{major: major, minor: minor, patch: patch}} <- Version.parse(version) do
      {:ok, {major, minor, patch}}
    else
      {:error, posix} -> {:error, posix}
      _other -> {:error, :no_version}
    end
  end

  defp format({major, minor, patch}), do: "#{major}.#{minor}.#{patch}"
end
