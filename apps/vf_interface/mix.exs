defmodule VfInterface.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_interface,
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

  # Callbacks only: no processes and no runtime dependencies.
  defp deps do
    [
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
