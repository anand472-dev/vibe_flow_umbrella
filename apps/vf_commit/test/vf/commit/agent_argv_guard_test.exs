defmodule Vf.Commit.AgentArgvGuardTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.{Agy, Claude, Codex, CommandSpec, FileFact, Prompt}
  alias Vf.Commit.PromptBuilder

  # Every line of this 300 KB diff carries the marker, so any diff bytes in argv are found.
  @marker "DIFF-BYTES-MARKER"
  @large_diff String.duplicate("+#{@marker} added line\n", 10_240)

  @files [%FileFact{path: "lib/big.ex", added: 10_240, deleted: 0, status: :modified}]

  setup do
    prompt = %Prompt{
      subject_max: 72,
      body_wrap: 72,
      style: :plain,
      files: @files,
      diff: @large_diff
    }

    %{prompt: prompt}
  end

  # AG-9 (I3): the commit-agent adapters are stubs in this build (ADR-E11), so none of them
  # builds an argv for a large diff. Each refuses with not_available.
  test "AG-9: the stub adapters build no argv for a large diff", %{prompt: prompt} do
    for agent <- [Claude, Codex, Agy] do
      assert {:error, {:not_available, _}} = agent.build(prompt), inspect(agent)
    end
  end

  # AG-9 (I3): the fake command is built here, shaped as an adapter's build/1 is (vf_interface
  # §7.2, §7.5): a fixed program in argv, and the prompt on stdin. The argv check is real only
  # as a check on this shape. The stronger part is that the prompt holds no diff bytes at all.
  test "AG-9: a fake agent's argv carries no diff bytes, and the prompt reaches it on stdin",
       %{prompt: prompt} do
    assert byte_size(@large_diff) == 300 * 1024
    spec = fake_build(prompt)

    refute argv_carries_diff?(spec.argv)
    assert spec.stdin == PromptBuilder.build(prompt)
    assert spec.stdin =~ "summarised below by file facts only"
    assert spec.stdin =~ "- lib/big.ex (modified, +10240 -0)"
    refute spec.stdin =~ @marker
  end

  test "AG-9: the check flags argv that carries diff bytes" do
    assert argv_carries_diff?(["fake-agent", "--diff", "+#{@marker} added line"])
    refute argv_carries_diff?(["fake-agent", "--prompt-from-stdin"])
  end

  # A fake agent command: a fixed program and flags, with the prompt on stdin.
  defp fake_build(prompt) do
    %CommandSpec{
      argv: ["fake-agent", "--prompt-from-stdin"],
      stdin: PromptBuilder.build(prompt),
      output_file: nil,
      timeout: 1_000
    }
  end

  defp argv_carries_diff?(argv), do: Enum.any?(argv, &String.contains?(&1, @marker))
end
