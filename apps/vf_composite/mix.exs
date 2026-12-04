defmodule VfComposite.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_composite,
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

  def application do
    [extra_applications: [:logger]]
  end

  # The composite verbs `rebase`, `update` and `sync`: a resumable step engine whose state lives in the
  # git directory of the repository. Git is read and written through vf_git (Vf.Git.Backend), the verbs
  # run through vf_pipeline, the branch model through vf_flow, the attestations through vf_ledger, and
  # the retest of sync through vf_quality. The app starts no process of its own.
  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:vf_flow, in_umbrella: true},
      {:vf_ledger, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:vf_quality, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
