defmodule Vf.Commit.ConfirmTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Confirm

  test "answer?/1 says yes for y and yes, in any case, after trimming" do
    for line <- ["y\n", "Y", "yes\n", "  YES  ", "Yes"], do: assert(Confirm.answer?(line))
  end

  test "answer?/1 says no for anything else, and for the end of input" do
    for line <- ["n\n", "", "no", "yep", "y es"], do: refute(Confirm.answer?(line))
    refute Confirm.answer?(:eof)
  end

  test "terminal/0 gives a confirm function" do
    assert is_function(Confirm.terminal(), 1)
  end
end
