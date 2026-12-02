defmodule VibeFlowUmbrella.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.5.0",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      test_coverage: [tool: ExCoveralls],
      dialyzer: [plt_add_apps: [:ex_unit]],
      releases: [
        vf_cli: [
          applications: [vf_cli: :permanent],
          include_executables_for: [:unix, :darwin, :windows],
          steps: [:assemble, &trim_release/1]
        ]
      ]
    ]
  end

  # Quality, docs and coverage run in the test env (Elixir 1.20 reads preferred_envs from cli/0).
  def cli do
    [
      preferred_envs: [
        quality: :test,
        docs: :test,
        coveralls: :test,
        "coveralls.html": :test
      ]
    ]
  end

  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: [:dev, :test], runtime: false},
      {:doctor, "~> 0.23", only: [:dev, :test], runtime: false}
    ]
  end

  @unused_erts_tools ~w(erlc erl_call yielding_c_fun epmd ct_run dialyzer typer to_erl)

  defp trim_release(release) do
    erts = release.path |> Path.join("erts-*") |> Path.wildcard() |> hd()
    Enum.each(@unused_erts_tools, &File.rm(Path.join([erts, "bin", &1])))

    Path.join(release.path, "lib/crypto-*/priv/lib/otp_test_engine.so")
    |> Path.wildcard()
    |> Enum.each(&File.rm!/1)

    native =
      [Path.join(erts, "bin/beam.smp")] ++
        Path.wildcard(Path.join(release.path, "lib/*/priv/**/*.so"))

    case strip_args(:os.type()) do
      nil -> :ok
      args -> Enum.each(native, &strip!(&1, args))
    end

    release
  end

  defp strip_args({:unix, :darwin}), do: ["-x"]
  defp strip_args({:unix, _}), do: ["--strip-unneeded"]
  defp strip_args(_), do: nil

  defp strip!(file, args) do
    case System.cmd("strip", args ++ [file], stderr_to_stdout: true) do
      {_, 0} -> :ok
      {out, code} -> Mix.raise("strip #{file} failed (#{code}): #{out}")
    end
  end

  # `ex_doc` is run as an executable by scripts/docs.sh, not as a dependency.
  # The vf.* tooling lives in scripts/ and is outside the coverage gate (it is not an app).
  defp aliases do
    [
      docs: ["compile", "cmd sh ../../scripts/docs_app.sh"],
      quality: ["run --no-start scripts/quality.exs"],
      "vf.smoke": ["run --no-start scripts/vf_smoke.exs"],
      "vf.cover": ["run --no-start scripts/vf_cover.exs"],
      "vf.timing": ["run --no-start scripts/vf_timing.exs"],
      "scripts.test": ["run --no-start scripts/run_tests.exs"]
    ]
  end
end
