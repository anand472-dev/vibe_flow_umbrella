defmodule Vf.CLI.TagSupport do
  @moduledoc """
  The helpers of the tag tests: a temporary umbrella (a repository with the root `mix.exs`, the apps
  given, and `mix.lock`, committed), the apps of a consistent umbrella, and the environment of a run.
  Everything is removed when the test exits, as `Vf.CLI.TestSupport.tmp/1` does.
  """

  import Vf.CLI.TestSupport, only: [tmp: 1, write!: 3]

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

  @doc "The text of the root `mix.exs` of an umbrella."
  @spec root_mix() :: String.t()
  def root_mix, do: @root_mix

  @doc "The text of an app's `mix.exs`, with its version literal, and its dependencies as text."
  @spec app_mix(String.t(), String.t(), String.t()) :: String.t()
  def app_mix(app, version, deps \\ "[]") do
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

  @doc """
  A temporary umbrella: a repository with the root `mix.exs`, the apps given as `{name, mix.exs text}`,
  a directory of `apps/` that is not an app, and the lock (nil for none), committed on the template.
  """
  @spec umbrella([{String.t(), String.t()}], String.t() | nil) :: Path.t()
  def umbrella(apps, lock \\ @lock) do
    root = TestRepo.copy(Path.join(tmp("umbrella"), "repo"))
    write!(root, "mix.exs", @root_mix)
    write!(root, "apps/notes/README.md", "not an app\n")
    for {app, text} <- apps, do: write!(root, "apps/#{app}/mix.exs", text)
    if lock, do: write!(root, "mix.lock", lock)
    commit(root, "umbrella")
    root
  end

  @doc "Stages everything in the repository and commits it."
  @spec commit(Path.t(), String.t()) :: String.t()
  def commit(root, message) do
    TestRepo.git!(root, ["add", "--all"])
    TestRepo.git!(root, ["commit", "-q", "-m", message])
  end

  @doc "The apps of a consistent umbrella: `vf_cli` depends on `vf_git` in the umbrella, and both are 0.1.0."
  @spec consistent() :: [{String.t(), String.t()}]
  def consistent do
    [
      {"vf_cli", app_mix("vf_cli", "0.1.0", "[{:vf_git, in_umbrella: true}]")},
      {"vf_git", app_mix("vf_git", "0.1.0")}
    ]
  end

  @doc "The environment of a run: fresh HOME and XDG_CONFIG_HOME, and no PATH."
  @spec env() :: %{String.t() => String.t()}
  def env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}
end
