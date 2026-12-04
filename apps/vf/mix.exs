defmodule Vf.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf,
      version: "0.5.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      escript: [main_module: Vf.Main, name: "vf"]
    ]
  end

  # The entry point (ADR-E08). It starts the run tree of every invocation (ADR-E16).
  def application do
    [mod: {Vf.Application, []}, extra_applications: [:logger]]
  end

  # The spool is opened by the entry for every pipeline action, and the flow verbs are the
  # pipeline actions that the entry routes.
  defp deps do
    [
      {:vf_cli, in_umbrella: true},
      {:vf_commit, in_umbrella: true},
      {:vf_delivery, in_umbrella: true},
      {:vf_composite, in_umbrella: true},
      {:vf_flow, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:vf_quality, in_umbrella: true},
      {:vf_release, in_umbrella: true},
      {:vf_spool, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:vf_test_mock, in_umbrella: true, only: :test},
      {:vf_git, in_umbrella: true},
      {:vf_ledger, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
