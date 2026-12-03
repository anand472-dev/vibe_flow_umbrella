defmodule VfGit.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_git,
      version: "0.2.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      elixirc_paths: elixirc_paths(Mix.env()),
      test_coverage: [tool: ExCoveralls]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  # git runs through the vendored git_wrapper_ex (ADR-E17), and every process it
  # starts runs through Vf.Exec. The app starts no process of its own (ADR-E16).
  defp deps do
    [
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:vf_interface, in_umbrella: true},
      {:git, path: "../../vendor/git_wrapper_ex"},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
