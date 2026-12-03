defmodule Vf.CLI.Debug.Event do
  @moduledoc """
  `vf debug event --data JSON-OBJECT` as a pipeline action (`Vf.Pipeline.Action`). It records one
  `debug` event whose payload is the JSON object, as given, and prints the id of the run.

  The argument is checked at preflight, so bad input exits 2 before anything is recorded. The printed
  id is the run's event id, which the `command` event carries. The `debug` event has an id of its own,
  minted by the record step. The action runs in a repository or outside one (`:repo_optional`). Its
  mutation is `:debug`, so the batch holds the trace, the `debug` event and the `command` event, and the
  `--data` value is redacted in the argv that the `command` event records.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Pipeline.{Cx, Emit}

  @usage "usage: debug event --data JSON-OBJECT"

  @impl true
  def name, do: "debug event"

  @impl true
  def needs, do: :repo_optional

  @impl true
  def mutation, do: :debug

  @impl true
  def preflight(%Cx{argv: argv} = cx) do
    with {:ok, _fields} <- fields(argv), do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: argv} = cx) do
    with {:ok, fields} <- fields(argv) do
      cx = cx |> Emit.emit(:debug, fields) |> Cx.say(cx.event_id <> "\n")
      {:ok, :pass, cx}
    end
  end

  defp fields(["debug", "event", "--data", json]) do
    case JSON.decode(json) do
      {:ok, %{} = fields} -> {:ok, fields}
      _not_an_object -> {:error, {:usage, "--data takes a JSON object"}}
    end
  end

  defp fields(_argv), do: {:error, {:usage, @usage}}
end
