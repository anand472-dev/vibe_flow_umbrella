defmodule Vf.Commit.Agent.FakeTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.{CommandSpec, Fake, Prompt, RawOutput}

  @prompt %Prompt{subject_max: 72, body_wrap: 72, style: :plain, files: [], diff: "+x\n"}

  # AF-1: a script that replies gives its text back through run and parse.
  test "AF-1: replying/1 runs to its text, and parse returns that text" do
    assert {:ok, raw} = Fake.run(Fake.replying("feat: x"), %CommandSpec{}, false)
    assert Fake.parse(raw) == {:ok, "feat: x"}
  end

  # AF-2: build/1 records the prompt it was given, and last_prompt/0 returns it.
  test "AF-2: build/1 records the prompt, and last_prompt/0 returns it" do
    Process.delete({Fake, :last_prompt})
    assert Fake.last_prompt() == nil

    spec = Fake.build(@prompt)

    assert Fake.last_prompt() == @prompt
    assert spec.stdin =~ "Write one commit message"
    assert spec.argv == ["fake-agent", "--prompt-from-stdin"]
  end

  # AF-3: a failing script parses to an exit error, with its stderr as the tail.
  test "AF-3: failing/2 parses to an exit error with the stderr tail" do
    assert {:ok, raw} = Fake.run(Fake.failing(2, "boom"), %CommandSpec{}, false)
    assert raw.stdout == ""
    assert Fake.parse(raw) == {:error, {:exit, 2, "boom"}}
  end

  test "the callbacks return their values, and the runner ignores the spec and the pty flag" do
    assert {Fake.name(), Fake.binary(), Fake.min_version(), Fake.needs_pty()} ==
             {"fake", "fake-agent", nil, false}

    spec = %CommandSpec{argv: ["/nonexistent/agent"], timeout: 1}
    assert {:ok, %RawOutput{stdout: "ok", exit: 0}} = Fake.run(Fake.replying("ok"), spec, true)
  end

  test "I2: last_prompt/0 reflects the most recent build/1 only" do
    other = %{@prompt | subject_max: 50}
    Fake.build(@prompt)
    Fake.build(other)

    assert Fake.last_prompt() == other
  end
end
