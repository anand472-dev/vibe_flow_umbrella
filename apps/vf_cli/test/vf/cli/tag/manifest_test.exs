defmodule Vf.CLI.Tag.ManifestTest do
  use ExUnit.Case, async: true

  alias Vf.CLI.Tag.Manifest

  test "project reads the app, the version and each dependency, with whether it is local" do
    text = """
    defmodule VfCli.MixProject do
      use Mix.Project

      def project do
        [app: :vf_cli, version: "0.1.0", deps: deps()]
      end

      defp deps do
        [
          {:vf_git, in_umbrella: true},
          {:vf_interface, "0.1.0", path: "../vf_interface"},
          {:vf_docs, path: "../vf_docs", version: "0.9.0"},
          {:jason, "~> 1.4"},
          {:excoveralls, "~> 0.18", only: :test, runtime: false},
          maybe_dep()
        ]
      end
    end
    """

    assert {:ok, project} = Manifest.project(text)
    assert project.app == "vf_cli"
    assert project.version == "0.1.0"

    assert project.deps == [
             %{name: "vf_git", version: nil, local: true},
             %{name: "vf_interface", version: "0.1.0", local: true},
             %{name: "vf_docs", version: "0.9.0", local: true},
             %{name: "jason", version: "~> 1.4", local: false},
             %{name: "excoveralls", version: "~> 0.18", local: false}
           ]
  end

  test "a version that is not a literal, and a missing app, are nil" do
    text = """
    defmodule Fixture.MixProject do
      use Mix.Project

      @version "0.1.0"

      def project do
        [version: @version, deps: []]
      end
    end
    """

    assert {:ok, %{app: nil, version: nil, deps: []}} = Manifest.project(text)
  end

  test "a project that is not a keyword list has no app, no version and no dependency" do
    text = """
    defmodule Fixture.MixProject do
      use Mix.Project

      def project, do: build()
    end
    """

    assert {:ok, %{app: nil, version: nil, deps: []}} = Manifest.project(text)
  end

  test "a text that is not Elixir is an error for both readers" do
    assert Manifest.project("defmodule (\n") == :error
    assert Manifest.lock("%{\n") == :error
  end

  test "lock reads the version of each hex package, and leaves git packages out" do
    text = """
    %{
      "bunt": {:hex, :bunt, "1.0.0", "hash", [:mix], [], "hexpm", "hash"},
      "vf_docs": {:git, "https://example.invalid/vf_docs.git", "abc", []}
    }
    """

    assert Manifest.lock(text) == {:ok, [{"bunt", "1.0.0"}]}
  end

  test "lock of a text that is not a map is an error" do
    assert Manifest.lock("[]") == :error
  end
end
