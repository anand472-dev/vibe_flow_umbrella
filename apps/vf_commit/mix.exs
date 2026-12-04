defmodule VfCommit.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_commit,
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

  # The commit action runs its own process only through Vf.Exec (the agent runner) and the git backend.
  def application do
    [extra_applications: [:logger]]
  end

  # The commit action (C19) reads the policy, runs the gate of the quality layer, records the attestation
  # through the ledger, and writes the commit through the backend. Git is reached through Vf.Git.Backend,
  # and Vf.Sign makes the signed commit. The agent adapters claude, codex and agy are stubs (ADR-E11).
  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:vf_ledger, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:vf_quality, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:vf_sign, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
