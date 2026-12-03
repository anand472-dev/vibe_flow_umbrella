defmodule Vf.CLI.TagTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.{FakeFlowBackend, Tag}
  alias Vf.TestRepo

  @root_mix """
  defmodule Umbrella.MixProject do
    use Mix.Project

    def project do
      [apps_path: "apps", version: "0.5.0", deps: []]
    end
  end
  """

  @lock """
  %{
    "bunt": {:hex, :bunt, "1.0.0", "hash", [:mix], [], "hexpm", "hash"},
    "jason": {:hex, :jason, "1.4.4", "hash", [:mix], [], "hexpm", "hash"}
  }
  """

  @passing """
  PASS versions: all apps have a plain version in their mix.exs
  PASS dependencies: path dependencies agree with the versions
  PASS lock: mix.lock has one version per package
  PASS tags: no tag to check
  """

  @not_built "vf tag: creating tags is not built yet\n"

  defp app_mix(app, version, deps \\ "[]") do
    """
    defmodule #{Macro.camelize(app)}.MixProject do
      use Mix.Project

      def project do
        [app: :#{app}, version: "#{version}", deps: deps()]
      end

      defp deps do
        #{deps}
      end
    end
    """
  end

  # A temporary umbrella: a repository with the root mix.exs, the apps given as `{name, mix.exs text}`,
  # a directory of `apps/` that is not an app, and the lock (nil for none), committed on the template.
  defp umbrella(apps, lock \\ @lock) do
    root = TestRepo.copy(Path.join(tmp("umbrella"), "repo"))
    write!(root, "mix.exs", @root_mix)
    write!(root, "apps/notes/README.md", "not an app\n")
    for {app, text} <- apps, do: write!(root, "apps/#{app}/mix.exs", text)
    if lock, do: write!(root, "mix.lock", lock)
    commit(root, "umbrella")
    root
  end

  defp commit(root, message) do
    TestRepo.git!(root, ["add", "--all"])
    TestRepo.git!(root, ["commit", "-q", "-m", message])
  end

  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

  # The run's exit code, and what the pipeline printed on each stream. A failed check exits 1, and
  # its report is printed on standard output, as the pipeline prints the output of any action that ran.
  defp run(root), do: run_action(Tag, ["tag", "--check"], root, env())

  defp assert_fails(root, expected), do: assert(run(root) == {1, expected, ""})

  defp consistent do
    [
      {"vf_cli", app_mix("vf_cli", "0.1.0", "[{:vf_git, in_umbrella: true}]")},
      {"vf_git", app_mix("vf_git", "0.1.0")}
    ]
  end

  test "every check passes on a consistent umbrella, and an app dir without a mix.exs is no app" do
    root = umbrella(consistent())

    assert run(root) == {0, @passing, ""}
  end

  test "tags that name the version of their commit pass, and a tag of no app is ignored" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "-a", "vf_cli-v0.1.0", "-m", "vf_cli 0.1.0"])
    TestRepo.git!(root, ["tag", "vf_git-v0.1.0"])
    TestRepo.git!(root, ["tag", "vf_gone-v9.9.9"])

    assert {0, out, ""} = run(root)
    assert out =~ "PASS tags: 2 tag(s) match their apps\n"
  end

  test "a tag stays a pass after its app is bumped, because it is checked at its own commit" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "vf_git-v0.1.0"])

    write!(root, "apps/vf_git/mix.exs", app_mix("vf_git", "0.2.0"))
    commit(root, "bump vf_git")

    assert {0, out, ""} = run(root)
    assert out =~ "PASS tags: 1 tag(s) match their apps\n"
  end

  test "a tag that names another version than its commit says is a failure, with exit 1" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "vf_git-v0.2.0"])

    assert_fails(
      root,
      String.replace(
        @passing,
        "PASS tags: no tag to check",
        "FAIL tags: vf_git-v0.2.0 names 0.2.0, but apps/vf_git/mix.exs at the tag says 0.1.0"
      )
    )
  end

  test "a tag on a commit where its app does not exist is a failure" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "vf_git-v0.1.0", "HEAD~1"])

    assert_fails(
      root,
      String.replace(
        @passing,
        "PASS tags: no tag to check",
        "FAIL tags: vf_git-v0.1.0: apps/vf_git/mix.exs cannot be read at the tag"
      )
    )
  end

  test "a tagged manifest that does not parse is a failure" do
    root = umbrella(consistent())
    write!(root, "apps/vf_git/mix.exs", "defmodule (\n")
    commit(root, "break vf_git")
    TestRepo.git!(root, ["tag", "vf_git-v0.1.0"])

    write!(root, "apps/vf_git/mix.exs", app_mix("vf_git", "0.1.0"))
    commit(root, "fix vf_git")

    assert {1, out, ""} = run(root)
    assert out =~ "FAIL tags: vf_git-v0.1.0: apps/vf_git/mix.exs at the tag does not parse\n"
  end

  test "a version that is not plain fails the versions check, whether it is a suffix or an attribute" do
    root =
      umbrella([
        {"vf_cli", app_mix("vf_cli", "0.1.0-rc.1")},
        {"vf_git",
         """
         defmodule VfGit.MixProject do
           use Mix.Project

           @version "0.1.0"

           def project do
             [app: :vf_git, version: @version, deps: []]
           end
         end
         """}
      ])

    assert_fails(
      root,
      String.replace(
        @passing,
        "PASS versions: all apps have a plain version in their mix.exs",
        "FAIL versions: apps/vf_cli/mix.exs has no plain version; apps/vf_git/mix.exs has no plain version"
      )
    )
  end

  test "a path dependency with a version that is not the app's version fails the dependencies check" do
    root =
      umbrella([
        {"vf_cli",
         app_mix("vf_cli", "0.1.0", """
         [
           {:vf_git, "0.0.9", path: "../vf_git"},
           {:vf_interface, path: "../vf_interface", version: "0.1.0"},
           {:vf_docs, path: "../vf_docs", version: "0.9.0"},
           {:jason, "~> 1.4"},
           {:excoveralls, "~> 0.18", only: :test, runtime: false}
         ]
         """)},
        {"vf_git", app_mix("vf_git", "0.1.0")},
        {"vf_interface", app_mix("vf_interface", "0.1.0")}
      ])

    assert {1, out, ""} = run(root)
    assert out =~ "FAIL dependencies: vf_cli depends on vf_git at 0.0.9, but vf_git is 0.1.0\n"
    assert out =~ "PASS lock: mix.lock has one version per package\n"
  end

  test "a package locked at two versions fails the lock check, and git entries are not versions" do
    lock = """
    %{
      "bunt": {:hex, :bunt, "1.0.0", "hash", [:mix], [], "hexpm", "hash"},
      "bunt": {:hex, :bunt, "1.0.1", "hash", [:mix], [], "hexpm", "hash"},
      "jason": {:hex, :jason, "1.4.4", "hash", [:mix], [], "hexpm", "hash"},
      "vf_docs": {:git, "https://example.invalid/vf_docs.git", "abc", []}
    }
    """

    root = umbrella(consistent(), lock)

    assert {1, out, ""} = run(root)
    assert out =~ "FAIL lock: bunt is locked at 1.0.0, 1.0.1\n"
  end

  test "a mix.lock that is missing or does not parse fails the lock check" do
    for lock <- [nil, "%{"] do
      root = umbrella(consistent(), lock)

      assert {1, out, ""} = run(root), inspect(lock)
      assert out =~ "FAIL lock: mix.lock cannot be read or parsed\n"
    end
  end

  test "a manifest that cannot be read has no version" do
    root = umbrella(consistent())
    File.chmod!(Path.join(root, "apps/vf_git/mix.exs"), 0o000)

    assert {1, out, ""} = run(root)
    assert out =~ "FAIL versions: apps/vf_git/mix.exs has no plain version\n"
  end

  test "a backend that refuses the calls fails the tags check, with exit 1" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["config", "--local", "vf.git.backend", "cli"])

    assert {1, out, ""} = run(root)
    assert out =~ "FAIL tags: git could not read the tags:"
  end

  test "a failed tag listing is a failed tags check in the report" do
    root = umbrella(consistent())
    Process.put(:failing, [:refs])

    assert {{:blocked, "tag-check-failed"}, out} =
             act_of(Tag, ["tag", "--check"], root, env(), FakeFlowBackend)

    assert out ==
             String.replace(
               @passing,
               "PASS tags: no tag to check",
               "FAIL tags: git could not read the tags: :boom"
             )
  end

  test "outside a repository is refused with exit 2, before the umbrella is read" do
    assert run(tmp("outside")) == {2, "", "vf tag: not in a git repository\n"}
  end

  test "a repository that is not a Mix umbrella is exit 2" do
    plain = TestRepo.copy(Path.join(tmp("plain"), "repo"))
    assert run(plain) == {2, "", "vf tag: not a Mix umbrella\n"}

    write!(plain, "mix.exs", @root_mix)
    assert run(plain) == {2, "", "vf tag: not a Mix umbrella\n"}

    no_root = TestRepo.copy(Path.join(tmp("no-root"), "repo"))
    write!(no_root, "apps/vf_git/mix.exs", app_mix("vf_git", "0.1.0"))
    assert run(no_root) == {2, "", "vf tag: not a Mix umbrella\n"}
  end

  test "the action refuses anything but --check, with exit 2, and creates nothing" do
    root = umbrella(consistent())

    assert run_action(Tag, ["tag"], root, env()) == {2, "", @not_built}
    assert run_action(Tag, ["tag", "vf_cli-v0.1.0"], root, env()) == {2, "", @not_built}
    assert TestRepo.git!(root, ["tag", "--list"]) == ""
  end

  test "the entry's refusal of vf tag names that creating tags is not built" do
    assert Tag.refuse(["tag"]) == {2, "", @not_built}
    assert Tag.refuse(["tag", "vf_cli-v0.1.0"]) == {2, "", @not_built}
  end
end
