defmodule Vf.Commit.ArgvTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Argv

  @usage {:error, {:usage, "usage: vf commit [-m MESSAGE] [-y|--yes]"}}

  test "a bare commit has no message and does not skip the review" do
    assert Argv.parse(["commit"]) == {:ok, %{message: nil, yes: false}}
  end

  test "-m takes the message as written, and -y or --yes skips the review" do
    assert Argv.parse(["commit", "-m", "feat: add x"]) ==
             {:ok, %{message: "feat: add x", yes: false}}

    assert Argv.parse(["commit", "-y"]) == {:ok, %{message: nil, yes: true}}
    assert Argv.parse(["commit", "--yes", "-m", "fix"]) == {:ok, %{message: "fix", yes: true}}
    assert Argv.parse(["commit", "-m", "-y"]) == {:ok, %{message: "-y", yes: false}}
  end

  test "a -m with a blank message, a -m with no message, and any other argument are usage errors" do
    assert Argv.parse(["commit", "-m", "   "]) == @usage
    assert Argv.parse(["commit", "-m"]) == @usage
    assert Argv.parse(["commit", "--amend"]) == @usage
    assert Argv.parse(["commit", "-y", "extra"]) == @usage
  end

  test "an argv that does not start with commit is a usage error" do
    assert Argv.parse(["push"]) == @usage
  end
end
