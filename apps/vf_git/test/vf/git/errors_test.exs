defmodule Vf.Git.ErrorsTest do
  use ExUnit.Case, async: true

  alias Vf.Git.Errors

  test "a non-zero exit is a failed call, with its code and output" do
    assert Errors.from_git({"fatal: bad revision", 128}) == {:failed, 128, "fatal: bad revision"}
  end

  test "a process that could not start is a spawn error" do
    assert Errors.from_git({:spawn, "enoent"}) == {:spawn, "enoent"}
  end

  test "a parse failure keeps the output it could not read" do
    assert Errors.from_git({:parse, "a\nb\nc"}) == {:parse, "a\nb\nc"}
  end

  test "a process that the timeout stopped is interrupted" do
    assert Errors.from_git(:timeout) == :interrupted
  end
end
