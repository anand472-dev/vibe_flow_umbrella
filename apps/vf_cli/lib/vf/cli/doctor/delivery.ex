defmodule Vf.CLI.Doctor.Delivery do
  @moduledoc """
  The delivery checks of `vf doctor` (design §5.4): the sinks in the user file, the program of
  each transporter sink, and the lines for what this build does not have (the backlog and the
  delivery daemon).
  """

  alias Vf.CLI.Doctor
  alias Vf.CLI.Doctor.Tools
  alias Vf.Config

  @doc "The delivery checks, for the sinks declared in `user_file`."
  @spec checks(Path.t(), map()) :: [Vf.CLI.Doctor.check()]
  def checks(user_file, env) do
    sink_lines(user_file, env) ++
      [
        {:warn, "delivery backlog: not built in this build"},
        {:warn, "delivery daemon: not built in this build"}
      ]
  end

  defp sink_lines(user_file, env) do
    case Config.sinks(user_file) do
      {:ok, %{sinks: sinks, warnings: warnings}} ->
        Enum.map(warnings, &{:warn, "sink: #{&1}"}) ++ Enum.flat_map(sinks, &sink_check(&1, env))

      {:error, reason} ->
        [{:fail, "sinks: #{Doctor.describe(reason)}"}]
    end
  end

  # A transporter sink's first word is the program, and it must be on PATH. The live transporter
  # is a stub in this build (ADR-E11), so that is a WARN too.
  defp sink_check(%{kind: "transporter", key: key, raw: %{"command" => [program | _args]}}, env) do
    case Tools.on_path(program, env) do
      nil ->
        [{:fail, "transporter sink #{key}: command #{program} is not on PATH"}]

      _path ->
        [
          {:pass, "sink #{key} (transporter)"},
          {:warn, "transporter sink #{key}: the live transporter is not built in this build"}
        ]
    end
  end

  defp sink_check(%{key: key, kind: kind}, _env), do: [{:pass, "sink #{key} (#{kind})"}]
end
