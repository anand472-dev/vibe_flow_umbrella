defmodule VfTestMock.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_test_mock,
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

  # Test-only doubles for the other apps. Nothing here runs in production.
  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
