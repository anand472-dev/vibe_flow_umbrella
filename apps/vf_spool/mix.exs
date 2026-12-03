defmodule VfSpool.MixProject do
  use Mix.Project

  def project do
    [
      app: :vf_spool,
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

  # :crypto is an OTP application, not a dependency (the frame checksum).
  def application do
    [extra_applications: [:crypto]]
  end

  # The spool (C04): the schema for the spool directory, the envelopes and the actor type come
  # from vf_schema. Nothing here reads the process environment: callers pass it in as PathEnv.
  # Test tooling only. The property test is a seeded in-test loop, so no stream_data.
  defp deps do
    [
      {:vf_testrepo, in_umbrella: true, only: :test},
      {:vf_schema, in_umbrella: true},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false}
    ]
  end
end
