defmodule VfPipeline.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_pipeline,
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
    [extra_applications: [:crypto]]
  end

  # The run order and the record step. Git is read through vf_git, and the policy through vf_config.
  # The spool, the flush kick, the waka builder and the reconcile slot are seams the caller injects,
  # so this app starts no process and depends on no entry app.
  defp deps do
    [
      {:vf_interface, in_umbrella: true},
      {:vf_schema, in_umbrella: true},
      {:vf_config, in_umbrella: true},
      {:vf_git, in_umbrella: true},
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]
end
