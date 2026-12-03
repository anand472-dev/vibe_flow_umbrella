defmodule Vf.GitTest do
  use ExUnit.Case, async: true

  test "impl/1 maps each backend name to its module" do
    assert Vf.Git.impl(:wrapper) == Vf.Git.Wrapper
    assert Vf.Git.impl(:cli) == Vf.Git.CLI
  end

  test "impl/1 has no clause for another name" do
    unknown = String.to_atom("git2")
    assert_raise FunctionClauseError, fn -> Vf.Git.impl(unknown) end
  end
end
