defmodule VfSchema.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_schema,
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

  # Stdlib only at runtime (ADR-E02). :crypto is an OTP application, not a dependency.
  def application do
    [extra_applications: [:crypto]]
  end

  # Test tooling only. The property tests are seeded in-test generators, so no stream_data.
  defp deps do
    [
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
