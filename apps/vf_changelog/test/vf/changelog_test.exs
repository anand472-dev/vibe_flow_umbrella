defmodule Vf.ChangelogTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  alias Vf.Changelog
  alias Vf.Changelog.Entry

  defp entry!(overrides \\ %{}) do
    attrs = Map.merge(%{summary: "Add the thing", topic: :feature, pr: 12}, overrides)
    {:ok, entry} = Entry.new(attrs)
    entry
  end

  defp write!(dir, content) do
    path = Path.join(dir, "CHANGELOG.md")
    File.write!(path, content)
    path
  end

  describe "bump_for/1" do
    test "returns the recorded bump" do
      assert Changelog.bump_for(entry!(%{bump: :patch})) == :patch
    end

    test "returns the topic default when no bump is recorded" do
      assert Changelog.bump_for(entry!()) == :minor
      assert Changelog.bump_for(entry!(%{topic: :bugfix})) == :patch
    end
  end

  describe "release_bump/1" do
    test "is nil for no entries" do
      assert Changelog.release_bump([]) == nil
    end

    test "is the bump of a single entry" do
      assert Changelog.release_bump([entry!(%{bump: :major})]) == :major
    end

    test "takes major over minor and patch" do
      entries = [
        entry!(%{bump: :patch}),
        entry!(%{bump: :major}),
        entry!(%{bump: :minor})
      ]

      assert Changelog.release_bump(entries) == :major
    end

    test "takes minor over patch" do
      entries = [entry!(%{bump: :patch}), entry!(%{bump: :minor})]
      assert Changelog.release_bump(entries) == :minor
    end

    test "is not cumulative: two patches make a patch" do
      entries = [entry!(%{bump: :patch}), entry!(%{bump: :patch})]
      assert Changelog.release_bump(entries) == :patch
    end

    test "counts the topic default of an entry without a recorded bump" do
      assert Changelog.release_bump([entry!(), entry!(%{bump: :patch})]) == :minor
      assert Changelog.release_bump([entry!(%{topic: :doc})]) == :patch
    end
  end

  describe "latest_version/1" do
    test "is 0.0.0 for no tags" do
      assert Changelog.latest_version([]) == {0, 0, 0}
    end

    test "is 0.0.0 when no tag matches" do
      tags = ["v1.2", "1.2.3", "v1.2.3-rc1", "v01.2.3", "release/v2.0.0", "vx.y.z"]
      assert Changelog.latest_version(tags) == {0, 0, 0}
    end

    test "is the version of a single matching tag" do
      assert Changelog.latest_version(["v0.1.0"]) == {0, 1, 0}
    end

    test "is the highest version, compared by number" do
      tags = ["v1.9.0", "v1.10.0", "v0.99.99", "v1.10.2"]
      assert Changelog.latest_version(tags) == {1, 10, 2}
    end

    test "ignores tags that do not match among matching ones" do
      tags = ["v2.0", "v1.4.0", "junk", "v3.0.0-beta"]
      assert Changelog.latest_version(tags) == {1, 4, 0}
    end
  end

  describe "next_version/2" do
    test "a major bump resets the minor and patch parts" do
      assert Changelog.next_version({1, 4, 7}, :major) == {2, 0, 0}
    end

    test "a minor bump resets the patch part" do
      assert Changelog.next_version({1, 4, 7}, :minor) == {1, 5, 0}
    end

    test "a patch bump increments only the patch part" do
      assert Changelog.next_version({1, 4, 7}, :patch) == {1, 4, 8}
    end
  end

  describe "format/1" do
    test "writes the topic default bump" do
      assert Changelog.format(entry!()) == "- minor: Add the thing (feature, PR #12)"
    end

    test "writes the recorded bump" do
      entry = entry!(%{bump: :major, topic: :bugfix, pr: 3})
      assert Changelog.format(entry) == "- major: Add the thing (bugfix, PR #3)"
    end
  end

  describe "record/2" do
    setup do
      dir = Tmp.dir("vf_changelog_")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      %{dir: dir}
    end

    test "creates a missing file with the title and an empty Unreleased section", %{dir: dir} do
      path = Path.join(dir, "CHANGELOG.md")

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n## Unreleased\n\n- minor: Add the thing (feature, PR #12)\n"
    end

    test "adds the bullet at the end of an existing Unreleased section", %{dir: dir} do
      path =
        write!(
          dir,
          "# Changelog\n\n## Unreleased\n\n- patch: Fix it (bugfix, PR #3)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
        )

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n## Unreleased\n\n- patch: Fix it (bugfix, PR #3)\n- minor: Add the thing (feature, PR #12)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
    end

    test "fills an Unreleased section that is empty", %{dir: dir} do
      path =
        write!(dir, "# Changelog\n\n## Unreleased\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n")

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n## Unreleased\n\n- minor: Add the thing (feature, PR #12)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
    end

    test "fills an Unreleased section at the end of the file", %{dir: dir} do
      path = write!(dir, "# Changelog\n\n## Unreleased\n\n- patch: Fix it (bugfix, PR #3)\n")

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n## Unreleased\n\n- patch: Fix it (bugfix, PR #3)\n- minor: Add the thing (feature, PR #12)\n"
    end

    test "adds the Unreleased section after the title when it is missing", %{dir: dir} do
      path = write!(dir, "# Changelog\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n")

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n## Unreleased\n\n- minor: Add the thing (feature, PR #12)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
    end

    test "adds the Unreleased section at the top of a file without a title", %{dir: dir} do
      path = write!(dir, "## 0.1.0\n\n- minor: Old (feature, PR #1)\n")

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "## Unreleased\n\n- minor: Add the thing (feature, PR #12)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
    end

    test "keeps every other line byte for byte", %{dir: dir} do
      original =
        "# Changelog\n\n" <>
          "Intro with  two spaces and a tab\t.\n\n" <>
          "## Unreleased\n\n" <>
          "### Fixed\n\n" <>
          "- patch: Keep  spacing   (bugfix, PR #2)  \n\n\n" <>
          "## 1.0.0\n\n" <>
          "### Added\n\n" <>
          "- Café menu\n\n" <>
          "```\n# not a heading\n```\n"

      path = write!(dir, original)

      assert Changelog.record(path, entry!()) == :ok

      assert File.read!(path) ==
               "# Changelog\n\n" <>
                 "Intro with  two spaces and a tab\t.\n\n" <>
                 "## Unreleased\n\n" <>
                 "### Fixed\n\n" <>
                 "- patch: Keep  spacing   (bugfix, PR #2)  \n" <>
                 "- minor: Add the thing (feature, PR #12)\n\n\n" <>
                 "## 1.0.0\n\n" <>
                 "### Added\n\n" <>
                 "- Café menu\n\n" <>
                 "```\n# not a heading\n```\n"
    end

    test "returns the error when the path cannot be read", %{dir: dir} do
      assert Changelog.record(dir, entry!()) == {:error, :eisdir}
    end

    test "returns the error when the file cannot be written", %{dir: dir} do
      path = Path.join([dir, "missing", "CHANGELOG.md"])

      assert Changelog.record(path, entry!()) == {:error, :enoent}
    end
  end

  describe "unreleased_entries/1" do
    setup do
      dir = Tmp.dir("vf_changelog_read_")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      %{dir: dir}
    end

    test "reads the bullets of the Unreleased section, in file order, and not those of other sections",
         %{dir: dir} do
      path =
        write!(
          dir,
          "# Changelog\n\n## Unreleased\n\n- minor: Add the thing (feature, PR #12)\n- patch: Fix it (bugfix, PR #3)\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n"
        )

      assert Changelog.unreleased_entries(path) ==
               {:ok,
                [
                  %Entry{summary: "Add the thing", bump: :minor, topic: :feature, pr: 12},
                  %Entry{summary: "Fix it", bump: :patch, topic: :bugfix, pr: 3}
                ]}
    end

    test "reads back the bullet that record/2 writes", %{dir: dir} do
      path = Path.join(dir, "CHANGELOG.md")
      entry = entry!(%{bump: :major, summary: "Break (on purpose)", topic: :feature, pr: 7})

      assert Changelog.record(path, entry) == :ok
      assert Changelog.unreleased_entries(path) == {:ok, [entry]}
    end

    test "is empty when the file has no Unreleased section, or the section has no bullet",
         %{dir: dir} do
      assert Changelog.unreleased_entries(write!(dir, "# Changelog\n\n## 0.1.0\n\n- minor: Old (feature, PR #1)\n")) ==
               {:ok, []}

      assert Changelog.unreleased_entries(write!(dir, "# Changelog\n\n## Unreleased\n\n")) ==
               {:ok, []}
    end

    test "skips the lines that are not bullets, and reads a CRLF line ending", %{dir: dir} do
      path =
        write!(
          dir,
          "## Unreleased\n\nSome prose.\n\n- minor: Keep (a) and (b) (feature, PR #5)\r\n"
        )

      assert Changelog.unreleased_entries(path) ==
               {:ok, [%Entry{summary: "Keep (a) and (b)", bump: :minor, topic: :feature, pr: 5}]}
    end

    test "a bullet of another form is :invalid_entry", %{dir: dir} do
      path = write!(dir, "## Unreleased\n\n- Add the thing (feature, PR #1)\n")

      assert Changelog.unreleased_entries(path) == {:error, :invalid_entry}
    end

    test "a bullet whose field does not parse gives the reason of Entry.new/1", %{dir: dir} do
      for {line, reason} <- [
            {"- Minor: Add (feature, PR #1)", :invalid_bump},
            {"- minor: Add (nonsense, PR #1)", :invalid_topic},
            {"- minor: Add (feature, PR #0)", :invalid_pr},
            {"- minor:    (feature, PR #1)", :empty_summary}
          ] do
        path = write!(dir, "## Unreleased\n\n#{line}\n")

        assert Changelog.unreleased_entries(path) == {:error, reason}, line
      end
    end

    test "returns the error when the file cannot be read", %{dir: dir} do
      assert Changelog.unreleased_entries(Path.join(dir, "missing.md")) == {:error, :enoent}
      assert Changelog.unreleased_entries(dir) == {:error, :eisdir}
    end
  end
end
