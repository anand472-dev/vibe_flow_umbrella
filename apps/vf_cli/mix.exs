defmodule VfCli.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_cli,
      version: "0.1.0",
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

  # The command line. It starts no process of its own: the run tree is built by the entry point (ADR-E16).
  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:vf_repo, in_umbrella: true},
      {:vf_commit, in_umbrella: true},
      {:vf_changelog, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
