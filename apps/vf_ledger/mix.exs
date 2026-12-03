defmodule VfLedger.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_ledger,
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

  # Git goes through a Vf.Git.Backend module that the caller passes in, so this app names no git
  # implementation. The attestation actor type comes from vf_schema.
  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:vf_git, in_umbrella: true, only: :test},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
