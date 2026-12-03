defmodule Vf.Flow.FlowErrorTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.FlowError

  test "a failed call names what it did, with the reason it gave" do
    assert FlowError.failed("could not move", {:failed, 128, "fatal: no\n"}) ==
             {:failed, "could not move: exit 128: fatal: no"}

    assert FlowError.failed("could not read", {:spawn, "no git"}) ==
             {:failed, "could not read: no git"}

    assert FlowError.failed("could not read", {:parse, "junk\n"}) ==
             {:failed, "could not read: unreadable output: junk"}

    assert FlowError.failed("could not read", :interrupted) ==
             {:failed, "could not read: interrupted"}

    assert FlowError.failed("could not read", :other) == {:failed, "could not read: :other"}
  end

  test "usage and refused name their tag" do
    assert FlowError.usage("bad") == {:usage, "bad"}
    assert FlowError.refused("stopped") == {:refused, "stopped"}
  end
end
