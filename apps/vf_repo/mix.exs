defmodule VfRepo.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_repo,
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

  # The HTTP client (:httpc) and TLS come from OTP. The git-level calls go through vf_git.
  def application do
    [extra_applications: [:inets, :ssl, :public_key, :logger]]
  end

  defp deps do
    [
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:vf_test_mock, in_umbrella: true, only: :test},
      {:vf_interface, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
