defmodule Vf.Pipeline.EmitTest do
  use ExUnit.Case, async: true

  alias Vf.Pipeline.{Cx, Emit}
  alias Vf.Schema.Kinds

  test "emit/3 adds a kind an action owns, with its payload struct" do
    cx = Emit.emit(%Cx{}, :gate, %{context: :commit, result: :pass, rules: []})

    assert [%{kind: :gate, payload: %Kinds.Gate{context: :commit, result: :pass}}] = cx.emitted
  end

  test "emit/3 keeps a debug object as given" do
    cx = Emit.emit(%Cx{}, :debug, %{"step" => 1})

    assert [%{kind: :debug, payload: %Kinds.Debug{fields: %{"step" => 1}}}] = cx.emitted
  end

  test "emit/3 adds the events in the order they are emitted" do
    cx =
      %Cx{}
      |> Emit.emit(:test_run, %{context: :test, recipe: "vf-test"})
      |> Emit.emit(:reconcile, %{findings: []})

    assert Enum.map(cx.emitted, & &1.kind) == [:test_run, :reconcile]
  end

  test "emit/3 refuses a kind that an action does not emit, which the pipeline writes itself" do
    for kind <- [:command, :trace, :waka] do
      assert_raise ArgumentError, ~r/does not emit a #{inspect(kind)} event/, fn ->
        Emit.emit(%Cx{}, kind, %{})
      end
    end
  end

  test "emit_flow/3 turns each ref change into a RefMove" do
    cx = Emit.emit_flow(%Cx{}, :publish, [%{name: "refs/tags/1.0.0", old: nil, new: "abc"}])

    assert [%{kind: :flow, payload: %Kinds.Flow{op: :publish, refs_changed: [move]}}] = cx.emitted
    assert %Kinds.RefMove{name: "refs/tags/1.0.0", old: nil, new: "abc"} = move
  end
end
