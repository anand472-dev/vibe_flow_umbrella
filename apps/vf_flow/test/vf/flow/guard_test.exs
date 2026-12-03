defmodule Vf.Flow.GuardTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{Delete, FaultRules, FaultyBackend, Init, Rename, Start, Status, TestRepo}

  setup do
    %{scratch: TestRepo.scratch()}
  end

  # The messages that the flow writes on its error paths must name no raw git command (NFR-5).
  @raw_git ~r/\bgit (?!repository)[a-z]/

  describe "FB-16" do
    test "the error messages of the verbs contain no raw git command", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "guard"))
      plain = TestRepo.plain(TestRepo.fresh(scratch, "plain"))

      messages = [
        message(TestRepo.run(Start, ["start", "feature/Bad_Name"], dir)),
        message(TestRepo.run(Start, ["start", "release/2.0"], dir)),
        message(TestRepo.run(Start, ["start", "feature/x-y"], dir)),
        message(TestRepo.run(Delete, ["delete", "feature/none", "-f"], dir)),
        message(TestRepo.run(Rename, ["rename", "feature/x-y", "bugfix/x-y"], dir)),
        message(TestRepo.run(Init, ["init", "extra"], plain)),
        message(TestRepo.run(Status, ["status"], plain)),
        message(
          failing(dir, Start, ["start", "feature/gw"], FaultRules.run_status(["worktree", "add"]))
        ),
        message(
          failing(
            dir,
            Rename,
            ["rename", "feature/x-y", "feature/x-z"],
            FaultRules.run_status(["symbolic-ref"])
          )
        ),
        message(failing(dir, Status, ["status"], FaultRules.callback(:refs)))
      ]

      assert length(Enum.reject(messages, &(&1 == ""))) == 10
      refute Enum.any?(messages, &(&1 =~ @raw_git))
    end
  end

  defp message(%{err: err}), do: err

  defp failing(dir, action, argv, rule) do
    cx = TestRepo.cx(dir, argv, fail: rule, backend: FaultyBackend)

    case TestRepo.act(action, cx) do
      {:error, {_tag, text}} -> %{err: text <> "\n"}
      other -> %{err: inspect(other)}
    end
  end
end
