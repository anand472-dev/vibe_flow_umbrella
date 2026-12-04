defmodule Vf.Commit.StubTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.{Agy, Claude, Codex}

  # IF-6: every commit-agent stub refuses build and parse with not_available, and returns
  # values for the callbacks that have no error case.
  test "IF-6: each stub refuses build and parse with not_available" do
    for stub <- [Claude, Codex, Agy] do
      assert {:error, {:not_available, message}} = stub.build(:prompt)
      assert message =~ "not built in this build"
      assert {:error, {:not_available, _}} = stub.parse(:raw)
    end
  end

  test "the plain callbacks return their true values" do
    assert {Claude.name(), Claude.binary(), Claude.min_version(), Claude.needs_pty()} ==
             {"claude", "claude", nil, false}

    assert {Codex.name(), Codex.binary(), Codex.needs_pty()} == {"codex", "codex", false}
    assert {Agy.name(), Agy.binary(), Agy.needs_pty()} == {"agy", "agy", true}
  end

  # AG-7: build and parse are deterministic (A-I1). The stubs return the same result for any
  # prompt, so this holds trivially here. It becomes a real check once an adapter builds commands.
  test "AG-7: build and parse give the same result for the same input" do
    prompts = [
      %Vf.Commit.Agent.Prompt{subject_max: 72, body_wrap: 72, style: :plain, files: [], diff: ""},
      %Vf.Commit.Agent.Prompt{
        subject_max: 50,
        body_wrap: 72,
        style: :conventional,
        files: [],
        diff: "+x"
      }
    ]

    for stub <- [Claude, Codex, Agy], prompt <- prompts do
      assert stub.build(prompt) == stub.build(prompt)

      assert stub.parse(%Vf.Commit.Agent.RawOutput{stdout: "x", stderr: "", exit: 0}) ==
               stub.parse(%Vf.Commit.Agent.RawOutput{stdout: "x", stderr: "", exit: 0})
    end
  end

  test "each stub implements the commit-agent behaviour" do
    for stub <- [Claude, Codex, Agy] do
      callbacks = stub.module_info(:attributes)[:behaviour] || []
      assert Vf.Commit.Agent in callbacks, inspect(stub)
    end
  end
end
