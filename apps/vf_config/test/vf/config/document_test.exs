defmodule Vf.Config.DocumentTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Document

  test "nested objects join their keys with dots" do
    assert Document.pairs(%{"commit" => %{"message" => %{"agent" => "claude"}}}) ==
             [{"commit.message.agent", "claude"}]
  end

  test "a literal dotted top-level key is the same pair as a nested one" do
    assert Document.pairs(%{"commit.max_lines" => 5}) == [{"commit.max_lines", 5}]
  end

  test "exclude drops top-level keys" do
    object = %{"namespace" => "acme", "locked" => [], "commit" => %{"max_lines" => 1}}

    assert Document.pairs(object, ["namespace", "locked"]) == [{"commit.max_lines", 1}]
  end

  test "an empty object is kept only when it declares a flow branch" do
    object = %{"commit" => %{}, "flow" => %{"topic" => %{"hotfix" => %{}}}}

    assert Document.pairs(object) == [{"flow.topic.hotfix", %{}}]
  end

  test "lists and nulls are values" do
    assert Document.pairs(%{"a" => [1, 2], "b" => nil}) |> Enum.sort() == [{"a", [1, 2]}, {"b", nil}]
  end
end
