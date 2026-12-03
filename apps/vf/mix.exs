defmodule Vf.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf,
      version: "0.1.0",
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

  defp deps do
    [
      {:vf_cli, in_umbrella: true},
      {:vf_pipeline, in_umbrella: true},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
