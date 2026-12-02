defmodule Vf.Config.RuntimeTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Runtime

  test "maps <NS>__<SEG>__<SEG> to a dotted key" do
    assert Runtime.pairs(%{"ACME__COMMIT__MAX_LINES" => "5"}, "acme") == [{"commit.max_lines", "5"}]
    assert Runtime.pairs(%{"VF__GIT__BACKEND__STATUS" => "cli"}, "vf") == [{"git.backend.status", "cli"}]
  end

  test "without a namespace no variable is policy" do
    assert Runtime.pairs(%{"ACME__COMMIT__MAX_LINES" => "5"}, nil) == []
  end

  test "single underscores, other namespaces, and empty segments are not policy" do
    vars = %{
      "ACME_COMMIT_MAX_LINES" => "1",
      "OTHER__COMMIT__MAX_LINES" => "2",
      "ACME____COMMIT" => "3",
      "ACME__COMMIT__" => "4",
      "ACME__" => "5"
    }

    assert Runtime.pairs(vars, "acme") == []
  end

  test "control variables are never policy" do
    vars = %{"VF_NO_FLUSH" => "1", "VF__ACTOR_FLAG" => "x", "VF__VERSION" => "0.5"}

    assert Runtime.pairs(vars, "vf") == []
  end
end
