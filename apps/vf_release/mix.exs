defmodule VfRelease.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_release,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [tool: ExCoveralls]
    ]
  end

  # The release phases of C13. This build holds the publish step: the forge upload of the dist/
  # files of a tag. It starts no process of its own.
  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:vf_repo, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:vf_test_mock, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
