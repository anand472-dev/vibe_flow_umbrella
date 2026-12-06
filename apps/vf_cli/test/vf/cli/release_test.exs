defmodule Vf.CLI.ReleaseTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.Release

  @env %{}

  @changelog """
  # Changelog

  ## Unreleased

  - minor: Add the release command (feature, PR #101)
  - patch: Fix a typo (doc, PR #102)

  ## 0.5.0

  - minor: Old (feature, PR #1)
  """

  setup do
    root = repo()
    write!(root, "mix.exs", project_mix(~s([apps_path: "apps", version: "0.5.0"])))
    write!(root, "CHANGELOG.md", @changelog)
    %{root: root}
  end

  # A root mix.exs with the given project keyword list, or with the given text as its project body.
  defp project_mix(body) do
    "defmodule Umbrella.MixProject do\n  use Mix.Project\n\n  def project do\n    #{body}\n  end\nend\n"
  end

  defp release(root), do: Release.run(["next"], root, @env)

  describe "next" do
    test "prints the highest bump and the next version, and changes no file", %{root: root} do
      before = Enum.map(["CHANGELOG.md", "mix.exs"], &:erlang.md5(File.read!(Path.join(root, &1))))

      assert release(root) == {0, "bump: minor\nnext: 0.6.0\n", ""}

      after_run = Enum.map(["CHANGELOG.md", "mix.exs"], &:erlang.md5(File.read!(Path.join(root, &1))))
      assert after_run == before
    end

    test "a patch-only release is a patch bump", %{root: root} do
      write!(root, "CHANGELOG.md", "## Unreleased\n\n- patch: Fix it (bugfix, PR #3)\n")

      assert release(root) == {0, "bump: patch\nnext: 0.5.1\n", ""}
    end

    test "a major entry is a major bump", %{root: root} do
      write!(root, "CHANGELOG.md", "## Unreleased\n\n- major: Break it (feature, PR #4)\n")

      assert release(root) == {0, "bump: major\nnext: 1.0.0\n", ""}
    end

    test "no entry under Unreleased prints that, and exits 0", %{root: root} do
      write!(root, "CHANGELOG.md", "# Changelog\n\n## Unreleased\n\n## 0.5.0\n\n- minor: Old (feature, PR #1)\n")

      assert release(root) == {0, "no unreleased entries\n", ""}
    end

    test "a missing CHANGELOG.md is exit 2 with the reason", %{root: root} do
      File.rm!(Path.join(root, "CHANGELOG.md"))

      assert release(root) == {2, "", "vf release: CHANGELOG.md: enoent\n"}
    end

    test "an entry that does not parse is exit 2 with its reason", %{root: root} do
      write!(root, "CHANGELOG.md", "## Unreleased\n\n- minor: Add it (nonsense, PR #1)\n")

      assert release(root) == {2, "", "vf release: CHANGELOG.md: invalid_topic\n"}
    end

    test "a missing mix.exs is exit 2 with the reason", %{root: root} do
      File.rm!(Path.join(root, "mix.exs"))

      assert release(root) == {2, "", "vf release: mix.exs: enoent\n"}
    end

    test "a mix.exs without a literal x.y.z version is exit 2", %{root: root} do
      for body <- [
            "[version: @version]",
            ~s([version: "0.5"]),
            "[",
            ~s([apps_path: "apps"])
          ] do
        write!(root, "mix.exs", project_mix(body))

        assert release(root) == {2, "", "vf release: mix.exs: no_version\n"}, body
      end
    end

    test "outside a git repository is exit 1" do
      plain = tmp("plain")

      assert Release.run(["next"], plain, @env) ==
               {1, "", "vf release: not inside a git repository\n"}
    end
  end

  describe "usage" do
    test "any other argument is a usage error with exit 2, and the usage line", %{root: root} do
      for args <- [[], ["previous"], ["next", "extra"], ["NEXT"]] do
        assert Release.run(args, root, @env) == {2, "", "usage: vf release next\n"}, inspect(args)
      end
    end
  end
end
