defmodule Vf.Schema.GoldenTest do
  use ExUnit.Case, async: true

  # S-1: one golden fixture per kind, minimal and full. Each fixture is read, written back, and
  # compared with the fixture. Hash-valued fields are compared by prefix and length (ADR-E04).

  alias Vf.Schema.Envelope

  @fixtures Path.expand("../../fixtures/envelopes", __DIR__)
  @hash ~r/\A(r|user|sha256):[0-9a-f]{16}\z/

  @names for kind <- ~w(command debug flow commit gate test_run reconcile trace waka),
             shape <- ~w(minimal full),
             do: "#{kind}-#{shape}"

  defp normalise(value) when is_binary(value) do
    if Regex.match?(@hash, value) do
      [prefix | _] = String.split(value, ":")
      prefix <> ":0000000000000000"
    else
      value
    end
  end

  defp normalise(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, normalise(v)} end)
  defp normalise(list) when is_list(list), do: Enum.map(list, &normalise/1)
  defp normalise(other), do: other

  for name <- @names do
    test "S-1 golden fixture #{name} round-trips" do
      json = File.read!(Path.join(@fixtures, unquote(name) <> ".json"))

      assert {:ok, envelope} = Envelope.from_json(json)

      written = envelope |> Envelope.to_json() |> JSON.decode!()
      assert normalise(written) == normalise(JSON.decode!(json))

      assert {:ok, ^envelope} = envelope |> Envelope.to_json() |> Envelope.from_json()
    end
  end
end
