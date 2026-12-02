defmodule Vf.Commit.AgentTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent

  describe "AG-2 validate/3 strips fences and blank lines" do
    test "a fence that wraps the whole message is removed, with the blank lines around it" do
      message = "\n\n```text\nFix parser\n\nBody line\n```\n\n"

      assert Agent.validate(message, 72) == {:ok, "Fix parser\n\nBody line"}
    end

    test "a fence without a language word is removed" do
      assert Agent.validate("```\nFix parser\n```", 72) == {:ok, "Fix parser"}
    end

    test "a fence inside the body is kept" do
      message = "Subject\n\n```elixir\ncode\n```"

      assert Agent.validate(message, 72) == {:ok, message}
    end

    test "a fence that opens but does not close is kept" do
      assert Agent.validate("```\nSubject", 72) == {:ok, "```\nSubject"}
    end

    test "CRLF endings are kept, and a fence with CRLF is removed" do
      assert Agent.validate("Subject\r\n\r\nBody", 72) == {:ok, "Subject\r\n\r\nBody"}
      assert Agent.validate("```\r\nFix parser\r\n```", 72) == {:ok, "Fix parser"}
    end

    test "only fences and blank ends are removed; the text is otherwise kept (A-I2)" do
      message = "Subject\n\nBody with    spaces  \n"

      assert Agent.validate(message, 72) == {:ok, "Subject\n\nBody with    spaces  "}
    end
  end

  describe "AG-3 empty input" do
    test "an empty message is refused" do
      assert Agent.validate("", 72) == {:error, :empty}
    end

    test "a whitespace-only message is refused" do
      assert Agent.validate("   \n\t\n  ", 72) == {:error, :empty}
    end

    test "a message that is only a fence is refused" do
      assert Agent.validate("```\n```", 72) == {:error, :empty}
    end
  end

  describe "AG-4 the subject length" do
    test "a subject of exactly subject_max characters is accepted" do
      subject = String.duplicate("a", 72)

      assert Agent.validate(subject, 72) == {:ok, subject}
    end

    test "a subject of 73 characters is refused, and not truncated" do
      subject = String.duplicate("a", 73)

      assert Agent.validate(subject, 72) == {:error, {:too_long, 72}}
    end

    test "the length counts graphemes, not bytes" do
      subject = String.duplicate("é", 72)

      assert Agent.validate(subject, 72) == {:ok, subject}
    end

    test "only the first line is the subject" do
      message = "Short subject\n" <> String.duplicate("a", 200)

      assert {:ok, ^message} = Agent.validate(message, 72)
    end

    test "a CRLF ending does not count towards the subject length" do
      subject = String.duplicate("a", 72)

      assert Agent.validate(subject <> "\r\nBody", 72) == {:ok, subject <> "\r\nBody"}
    end
  end

  describe "AG-5 the Co-Authored-By trailer" do
    test "a Co-Authored-By trailer is refused with the flag off" do
      message = "Subject\n\nCo-Authored-By: Someone <someone@example.com>"

      assert {:error, {:malformed, reason}} = Agent.validate(message, 72)
      assert reason == "message contains a Co-Authored-By: trailer"
    end

    test "a Co-Authored-By trailer is accepted with the flag on" do
      message = "Subject\n\nCo-Authored-By: Someone <someone@example.com>"

      assert Agent.validate(message, 72, allow_coauthor: true) == {:ok, message}
    end

    test "the check is case-sensitive, as the trailer is written" do
      assert {:ok, _} = Agent.validate("Subject\n\nco-authored-by: someone", 72)
    end
  end

  describe "AG-6 the conventional style" do
    test "a subject that is not conventional is refused" do
      assert Agent.validate("Fix stuff", 72, style: :conventional) ==
               {:error, {:malformed, "Fix stuff"}}
    end

    test "conventional subjects are accepted, with and without scope and breaking marker" do
      for subject <- [
            "fix: handle empty input",
            "fix(parser): handle empty input",
            "feat!: drop support",
            "feat(scope)!: drop support"
          ] do
        assert Agent.validate(subject, 72, style: :conventional) == {:ok, subject}
      end
    end

    test "a capitalised type, a missing space, or no description is refused" do
      for subject <- ["Feat: x", "fix:x", "fix: ", "fix(: x", "fix"] do
        assert {:error, {:malformed, ^subject}} =
                 Agent.validate(subject, 72, style: :conventional)
      end
    end

    test "the plain style accepts any subject" do
      assert Agent.validate("Fix stuff", 72, style: :plain) == {:ok, "Fix stuff"}
    end

    test "the conventional check reads the subject, not the body" do
      assert {:ok, _} =
               Agent.validate("fix: ok\n\nFix stuff in the body", 72, style: :conventional)
    end
  end

  describe "validate/2 uses the defaults" do
    test "a plain subject is accepted and a co-author trailer is refused" do
      assert Agent.validate("Fix stuff", 72) == {:ok, "Fix stuff"}
      assert {:error, {:malformed, _}} = Agent.validate("Subject\nCo-Authored-By: x", 72)
    end
  end

  test "a style other than plain or conventional is a programming error" do
    style = String.to_atom("loud")

    assert_raise FunctionClauseError, fn -> Agent.validate("Fix", 72, style: style) end
  end

  describe "F-I1 style totality of validate" do
    @awkward [
      "",
      " ",
      "\n",
      "\r\n",
      "```",
      "``` \n```",
      "é\n\nü",
      "fix: \n",
      "Co-Authored-By:",
      String.duplicate("x\n", 500),
      "\t\n\t"
    ]

    test "validate/3 returns {:ok, _} or a tagged error, and never raises" do
      for message <- @awkward, style <- [:plain, :conventional], allow <- [true, false] do
        result = Agent.validate(message, 10, style: style, allow_coauthor: allow)

        assert match?({:ok, _}, result) or match?({:error, _}, result), inspect(message)
      end
    end
  end

  test "CN-2: the behaviour module is at most 400 lines" do
    lines = "lib/vf/commit/agent.ex" |> File.read!() |> String.split("\n") |> length()

    assert lines <= 400
  end
end
