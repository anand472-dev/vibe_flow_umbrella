defmodule Vf.Changelog do
  @moduledoc """
  Changelog entries and the semver computation of a release.

  This library never runs git. The current version is the highest
  `vMAJOR.MINOR.PATCH` tag on `master`, and the caller passes the tag names to
  `latest_version/1`. Tags that do not match the pattern are ignored. With no
  matching tag, the current version is `0.0.0`.

  A release takes the highest bump among its entries (`release_bump/1`, see
  `Vf.Changelog.Entry` for the rule) and applies it once to the current version
  with `next_version/2`.

  `record/2` writes an entry to the changelog file at a path that the caller
  passes, normally `CHANGELOG.md` at the repository root. Each entry is one bullet
  at the end of the `## Unreleased` section:

      - <bump>: <summary> (<topic>, PR #<n>)

  A missing file is created with a `# Changelog` title and an empty `## Unreleased`
  section. A file without that section gets it after its title. Every other line of
  the file is kept byte for byte. `unreleased_entries/1` reads those bullets back.
  """

  alias Vf.Changelog.Entry

  @type version :: {non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @ranks %{patch: 0, minor: 1, major: 2}
  @skeleton "# Changelog\n\n## Unreleased\n"
  @bullet ~r/^- (\w+): (.+) \((\w+), PR #(\d+)\)$/

  @doc """
  Returns the bump of an entry: its recorded bump, or the default bump of its topic.
  """
  @spec bump_for(Entry.t()) :: Entry.bump()
  def bump_for(%Entry{bump: nil, topic: topic}), do: Entry.default_bump(topic)
  def bump_for(%Entry{bump: bump}), do: bump

  @doc """
  Returns the highest bump among the entries, or `nil` when there are none.
  """
  @spec release_bump([Entry.t()]) :: Entry.bump() | nil
  def release_bump([]), do: nil

  def release_bump(entries) do
    entries
    |> Enum.map(&bump_for/1)
    |> Enum.max_by(&Map.fetch!(@ranks, &1))
  end

  @doc """
  Returns the current version: the highest `vMAJOR.MINOR.PATCH` tag among the tag
  names, or `{0, 0, 0}` when no tag matches. Tags that do not match are ignored.
  """
  @spec latest_version([String.t()]) :: version()
  def latest_version(tags) do
    versions = Enum.flat_map(tags, &parse_tag/1)
    Enum.max([{0, 0, 0} | versions])
  end

  @doc """
  Returns the version that follows `current` after a bump. A major bump resets the
  minor and patch parts, and a minor bump resets the patch part.
  """
  @spec next_version(version(), Entry.bump()) :: version()
  def next_version({major, _minor, _patch}, :major), do: {major + 1, 0, 0}
  def next_version({major, minor, _patch}, :minor), do: {major, minor + 1, 0}
  def next_version({major, minor, patch}, :patch), do: {major, minor, patch + 1}

  @doc """
  Returns the changelog bullet of an entry, without a line break:
  `- <bump>: <summary> (<topic>, PR #<n>)`. The bump is the one from `bump_for/1`.
  """
  @spec format(Entry.t()) :: String.t()
  def format(%Entry{} = entry) do
    "- #{bump_for(entry)}: #{entry.summary} (#{entry.topic}, PR ##{entry.pr})"
  end

  @doc """
  Writes an entry as a bullet at the end of the `## Unreleased` section of the
  changelog file at `path`. A missing file is created first. Returns `:ok`, or
  `{:error, reason}` when the file cannot be read or written.
  """
  @spec record(Path.t(), Entry.t()) :: :ok | {:error, File.posix()}
  def record(path, %Entry{} = entry) do
    bullet = format(entry)

    with {:ok, content} <- read(path) do
      File.write(path, insert(content, bullet))
    end
  end

  @doc """
  Reads the entries under `## Unreleased` in the changelog file at `path`, in file order.
  Each bullet is read back in the form that `format/1` writes, and its fields are checked by
  `Entry.new/1`. Lines that are not bullets are skipped. Returns `{:error, posix}` when the file
  cannot be read, and `{:error, reason}` for the first bullet that does not parse: the reason of
  `Entry.new/1`, or `:invalid_entry` for a bullet of another form.
  """
  @spec unreleased_entries(Path.t()) ::
          {:ok, [Entry.t()]} | {:error, File.posix() | Entry.reason() | :invalid_entry}
  def unreleased_entries(path) do
    with {:ok, content} <- File.read(path) do
      bullets =
        content
        |> String.split("\n")
        |> unreleased_section()
        |> Enum.filter(&String.starts_with?(&1, "- "))
        |> Enum.map(&parse_bullet/1)

      case Enum.find(bullets, &match?({:error, _}, &1)) do
        nil -> {:ok, Enum.map(bullets, fn {:ok, entry} -> entry end)}
        error -> error
      end
    end
  end

  defp parse_tag(tag) do
    pattern = ~r/^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/

    case Regex.run(pattern, tag, capture: :all_but_first) do
      nil -> []
      parts -> [parts |> Enum.map(&String.to_integer/1) |> List.to_tuple()]
    end
  end

  defp read(path) do
    case File.read(path) do
      {:error, :enoent} -> {:ok, @skeleton}
      result -> result
    end
  end

  defp insert(content, bullet) do
    content
    |> String.split("\n")
    |> put_bullet(bullet)
    |> Enum.join("\n")
  end

  defp put_bullet(lines, bullet) do
    case Enum.find_index(lines, &unreleased?/1) do
      nil -> add_section(lines, bullet)
      heading -> add_bullet(lines, heading, bullet)
    end
  end

  # The section goes after the title, or at the top of a file without one.
  defp add_section(lines, bullet) do
    case Enum.find_index(lines, &String.starts_with?(&1, "# ")) do
      nil ->
        ["## Unreleased", "", bullet, "" | lines]

      title ->
        {head, tail} = Enum.split(lines, title + 1)
        head ++ ["", "## Unreleased", "", bullet] ++ tail
    end
  end

  defp add_bullet(lines, heading, bullet) do
    {head, rest} = Enum.split(lines, heading + 1)
    {section, tail} = Enum.split_while(rest, &(not section_end?(&1)))

    case last_content(section) do
      nil ->
        head ++ ["", bullet] ++ section ++ tail

      last ->
        {upto_last, after_last} = Enum.split(section, last + 1)
        head ++ upto_last ++ [bullet] ++ after_last ++ tail
    end
  end

  # The index of the last line that is not blank, or nil when the section has none.
  defp last_content(section) do
    case section |> Enum.reverse() |> Enum.find_index(&(String.trim(&1) != "")) do
      nil -> nil
      from_end -> length(section) - from_end - 1
    end
  end

  # The lines of the `## Unreleased` section, or none when the file has no such section.
  defp unreleased_section(lines) do
    case Enum.find_index(lines, &unreleased?/1) do
      nil -> []
      heading -> lines |> Enum.drop(heading + 1) |> Enum.take_while(&(not section_end?(&1)))
    end
  end

  defp parse_bullet(line) do
    case Regex.run(@bullet, String.trim_trailing(line), capture: :all_but_first) do
      [bump, summary, topic, pr] ->
        Entry.new(%{
          bump: Entry.lookup(bump),
          summary: summary,
          topic: Entry.lookup(topic),
          pr: String.to_integer(pr)
        })

      nil ->
        {:error, :invalid_entry}
    end
  end

  defp unreleased?(line), do: String.trim_trailing(line) == "## Unreleased"

  defp section_end?(line), do: String.starts_with?(line, ["# ", "## "])
end
