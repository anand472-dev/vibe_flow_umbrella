defmodule VfDelivery.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_delivery,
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

  # The delivery of spooled events (C05): the sinks, the flush pass and the flush kick. The sink
  # behaviour and the pipeline action behaviour are in vf_interface. The app starts no process: the
  # flush is a function, and the background flush is a detached OS process (ADR-E07).
  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:vf_spool, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
