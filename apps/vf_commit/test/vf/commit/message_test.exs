defmodule Vf.Commit.MessageTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.{Agy, Claude, Codex, Fake}
  alias Vf.Commit.{Diff, Message}
  alias Vf.Commit.Support
  alias Vf.Config.Policy

  @diff %Diff{files: [], diff: "+x\n", added: 1, deleted: 0}

  defmodule Refuser do
    @moduledoc "A runner that refuses every run with the error it was given (test-only)."

    @doc "Returns the error as the run's failure."
    @spec run(term(), Vf.Commit.Agent.CommandSpec.t(), boolean()) :: {:error, term()}
    def run(error, _spec, _needs_pty?), do: {:error, error}
  end

  defp policy(values \\ %{}), do: %Policy{values: values, sources: %{}}

  defp replying(text), do: {Support.Recorder, {self(), Fake.replying(text)}}

  test "adapter/1 names the three adapters of this build, and no others" do
    assert Message.adapter("claude") == {:ok, Claude}
    assert Message.adapter("codex") == {:ok, Codex}
    assert Message.adapter("agy") == {:ok, Agy}
    assert Message.adapter("copilot") == :error
    assert Message.adapter("cursor") == :error
  end

  describe "draft/4" do
    test "the adapter's text is validated and returned, and the command gets the default timeout" do
      assert Message.draft(Fake, replying("feat: add x\n"), policy(), @diff) ==
               {:ok, "feat: add x"}

      assert_received {:spec, %{timeout: 60_000}}
    end

    test "the policy's timeout replaces the one the command spec gives" do
      values = %{"commit.message.timeout_secs" => {:int, 7}}

      assert {:ok, _text} = Message.draft(Fake, replying("feat: x"), policy(values), @diff)
      assert_received {:spec, %{timeout: 7_000}}
    end

    test "a failing script is refused with its exit code and its stderr" do
      runner = {Support.Recorder, {self(), Fake.failing(2, "boom")}}

      assert Message.draft(Fake, runner, policy(), @diff) ==
               {:error, {:refused, "agent fake exited with 2: boom"}}
    end

    test "an adapter that cannot build its command is refused with its own words" do
      assert {:error, {:refused, message}} = Message.draft(Claude, replying("x"), policy(), @diff)
      assert message == "agent claude: the claude agent is not built in this build"
    end

    test "a run that fails is refused with the words for its error" do
      assert Message.draft(Fake, {Refuser, {:timeout, 9}}, policy(), @diff) ==
               {:error, {:refused, "agent fake timed out after 9 ms"}}
    end

    test "an empty answer is refused, not committed" do
      assert Message.draft(Fake, replying("\n  \n"), policy(), @diff) ==
               {:error, {:refused, "agent fake wrote an empty message"}}
    end

    test "a subject longer than the limit is refused, and not truncated" do
      subject = String.duplicate("a", 73)

      assert Message.draft(Fake, replying(subject), policy(), @diff) ==
               {:error,
                {:refused,
                 "agent fake wrote a subject longer than 72 characters; the message is not truncated"}}
    end

    test "the subject limit and the co-author flag come from the policy" do
      short = %{"commit.message.subject_max" => {:int, 10}}

      assert {:error, {:refused, message}} =
               Message.draft(Fake, replying("twelve chars"), policy(short), @diff)

      assert message =~ "longer than 10 characters"

      trailer = "fix: x\n\nCo-Authored-By: Someone <vf@example.invalid>"
      assert {:error, {:refused, _}} = Message.draft(Fake, replying(trailer), policy(), @diff)

      allowed = %{"commit.message.allow_coauthor" => {:bool, true}}
      assert {:ok, _} = Message.draft(Fake, replying(trailer), policy(allowed), @diff)
    end

    test "the conventional style refuses a subject that is not in that form" do
      style = %{"commit.message.style" => {:str, "conventional"}}

      assert Message.draft(Fake, replying("Fix stuff"), policy(style), @diff) ==
               {:error, {:refused, "agent fake wrote a malformed message: Fix stuff"}}

      assert Message.draft(Fake, replying("fix(parser): x"), policy(style), @diff) ==
               {:ok, "fix(parser): x"}
    end

    test "the prompt carries the diff's files, and the full diff while it is under the cap" do
      diff = %Diff{
        files: [%Vf.Commit.Agent.FileFact{path: "a.ex", added: 1, deleted: 0, status: :added}],
        diff: "+hello\n",
        added: 1,
        deleted: 0
      }

      assert {:ok, _} = Message.draft(Fake, replying("feat: x"), policy(), diff)
      assert Fake.last_prompt().files == diff.files
      assert Fake.last_prompt().diff == "+hello\n"
      assert Fake.last_prompt().style == :plain
    end
  end

  describe "describe/2" do
    test "each agent failure is named in words, with its agent" do
      assert Message.describe("fake", :empty) == "agent fake wrote an empty message"
      assert Message.describe("fake", {:too_long, 72}) =~ "longer than 72 characters"

      assert Message.describe("fake", {:malformed, "Fix"}) ==
               "agent fake wrote a malformed message: Fix"

      assert Message.describe("fake", {:exit, 2, "boom\n"}) == "agent fake exited with 2: boom"
      assert Message.describe("fake", {:exit, 2, " \n"}) == "agent fake exited with 2"

      assert Message.describe("fake", {:not_found, "/x/agent"}) ==
               "agent fake is not installed: /x/agent was not found"

      assert Message.describe("fake", {:timeout, 500}) == "agent fake timed out after 500 ms"
      assert Message.describe("fake", {:io, "no pty"}) == "agent fake could not run: no pty"
      assert Message.describe("fake", {:not_available, "stub"}) == "agent fake: stub"
      assert Message.describe("fake", {:unknown, "x"}) == "agent fake is unknown: x"
    end
  end

  test "the consent and review questions name the agent, the diff, and the message" do
    diff = %Diff{
      files: [%Vf.Commit.Agent.FileFact{path: "a", added: 1, deleted: 0, status: :added}],
      diff: "+x\n"
    }

    assert Message.consent_question("claude", diff) ==
             "Send the staged diff (1 file, 3 bytes) to the claude agent to write the commit message?"

    assert Message.review_question("feat: x") == "Commit this message?\n\nfeat: x\n"
  end
end
