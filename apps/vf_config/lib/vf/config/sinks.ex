defmodule Vf.Config.Sinks do
  @moduledoc """
  Loads sink declarations from the user file (design §4, D26). It reads the `sinks`
  array of every namespace object. A sink has a `name` and a `kind`, and its key is
  `<namespace>.<name>`. A sink of an unsupported kind is a warning, and is not loaded.
  """

  alias Vf.Config.{Files, SinkLoad}

  @kinds ["otlp", "transporter"]

  @doc "Reads the sinks of every namespace object in the user file."
  @spec load(Path.t()) :: {:ok, SinkLoad.t()} | {:error, Vf.Config.config_error()}
  def load(user_file) do
    with {:ok, document} <- Files.read_json(user_file) do
      Enum.reduce_while(document || %{}, {:ok, %SinkLoad{}}, &add_namespace_step/2)
    end
  end

  defp add_namespace_step({namespace, object}, {:ok, acc}) do
    namespace |> add_namespace(object, acc) |> continue_or_halt()
  end

  defp add_namespace(namespace, %{} = object, acc) do
    case Map.get(object, "sinks", []) do
      entries when is_list(entries) ->
        Enum.reduce_while(entries, {:ok, acc}, &add_entry_step(namespace, &1, &2))

      _other ->
        {:error, {:invalid, "#{namespace}.sinks", "sinks must be a JSON array"}}
    end
  end

  defp add_namespace(namespace, _other, acc) do
    {:ok, %{acc | warnings: acc.warnings ++ ["#{namespace} is not an object; it is ignored"]}}
  end

  defp add_entry_step(namespace, entry, {:ok, acc}) do
    namespace |> add_sink(entry, acc) |> continue_or_halt()
  end

  defp continue_or_halt({:ok, acc}), do: {:cont, {:ok, acc}}
  defp continue_or_halt({:error, _reason} = error), do: {:halt, error}

  defp add_sink(namespace, entry, acc) do
    with {:ok, name, kind} <- sink_fields(namespace, entry),
         :ok <- sink_command(namespace <> "." <> name, kind, entry) do
      key = namespace <> "." <> name

      cond do
        Enum.any?(acc.sinks, &(&1.key == key)) ->
          {:error, {:invalid, key, "the sink is declared twice"}}

        kind in @kinds ->
          {:ok, %{acc | sinks: acc.sinks ++ [%{key: key, kind: kind, raw: entry}]}}

        true ->
          warning = "sink #{key} has unsupported kind #{kind}; it is ignored"
          {:ok, %{acc | warnings: acc.warnings ++ [warning]}}
      end
    end
  end

  defp sink_fields(namespace, %{"name" => name, "kind" => kind} = _entry)
       when is_binary(name) and is_binary(kind) do
    if Regex.match?(~r/^[a-z][a-z0-9_-]*$/, name),
      do: {:ok, name, kind},
      else: {:error, {:invalid, "#{namespace}.sinks", "sink name #{inspect(name)} is not valid"}}
  end

  defp sink_fields(namespace, _entry) do
    {:error, {:invalid, "#{namespace}.sinks", "each sink needs a string name and kind"}}
  end

  # A transporter sink names the program that runs it, as an argv list (design/vf_cli.md §8.1).
  defp sink_command(key, "transporter", entry) do
    case Map.get(entry, "command") do
      [_ | _] = command ->
        if Enum.all?(command, &(is_binary(&1) and &1 != "")), do: :ok, else: invalid_command(key)

      _other ->
        invalid_command(key)
    end
  end

  defp sink_command(_key, _kind, _entry), do: :ok

  defp invalid_command(key) do
    {:error, {:invalid, key, "a transporter sink needs a command: a non-empty list of strings"}}
  end
end
