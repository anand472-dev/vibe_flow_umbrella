defmodule Vf.Commit.ActionTest do
  # The flow is tested with the fake agent, the recording runner and real git in a temporary repository.
  use ExUnit.Case, async: true

  alias Vf.Commit.Action
  alias Vf.Commit.Agent
  alias Vf.Commit.Agent.Fake
  alias Vf.Commit.Support
  alias Vf.Commit.Support.Backend
  alias Vf.Commit.Support.Recorder
  alias Vf.Commit.Write
  alias Vf.Ledger
  alias Vf.Ledger.Attestation
  alias Vf.Pipeline.{Cx, Repo}
  alias Vf.TestRepo

  @marker "DIFF-BODY-MARKER"

  # A repository with one staged file, and a run of `commit` in it.
  defp staged_repo(name, codes \\ %{"vf-check" => 0, "vf-test" => 0}) do
    {root, env} = Support.repo(name, codes)
    Support.stage!(root, "lib/a.ex", "x\n")
    {root, env}
  end

  # The flow's action: an agent that replies `text`, with a runner that records the command, and a
  # confirm that says yes and records each question.
  defp action(opts \\ []) do
    base = %Action{
      message: nil,
      yes: false,
      agent: {Fake, nil},
      runner: {Recorder, {self(), Fake.replying("feat: add x")}},
      confirm: asking(true)
    }

    struct(base, opts)
  end

  defp asking(answer) do
    test = self()

    fn question ->
      send(test, {:asked, question})
      answer
    end
  end

  defp head(root), do: TestRepo.git!(root, ["rev-parse", "HEAD"])

  # Moves the branch to a new commit with HEAD's tree, as another writer would, and returns it.
  defp move_branch!(root) do
    tree = TestRepo.git!(root, ["rev-parse", "HEAD^{tree}"])
    moved = TestRepo.git!(root, ["commit-tree", tree, "-p", "HEAD", "-m", "moved elsewhere"])
    TestRepo.git!(root, ["update-ref", "refs/heads/main", moved])
    moved
  end

  # Makes the branch read (HEAD) answer with `reply`.
  defp answer_branch_read(reply) do
    Backend.hook(:head, fn _args -> {:return, reply} end)
  end

  defp notes(root, env), do: Ledger.tip(Support.ledger(root, env))

  describe "the flow of an agent message" do
    # CM-1 (I4): consent and review are given, and the commit has the fake's message, recorded as agent:fake.
    test "CM-1: an agent message, with consent and review given, is committed as agent:fake (I4)" do
      {root, env} = staged_repo("vf_commit_cm1_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      assert {:ok, :pass, cx} = Action.run(action(), cx)

      assert_received {:asked, consent}
      assert consent =~ "to the fake agent"
      assert_received {:asked, review}
      assert review =~ "feat: add x"

      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "feat: add x"
      assert head(root) != parent
      assert TestRepo.git!(root, ["rev-parse", "HEAD~1"]) == parent

      assert [%{message_source: "agent:fake", result: :pass, parent: ^parent, sha: sha}] =
               Support.commit_events(cx)

      assert sha == head(root)
      assert {:ok, [%Attestation{commit: ^sha}]} = Ledger.read(Support.ledger(root, env), sha)
      assert Support.output(cx) =~ "feat: add x"
    end

    # CM-2 (I5): an agent that exits 2 refuses the commit, and the index and the refs are unchanged.
    test "CM-2: an agent that exits 2 refuses the commit, and the index and the refs stay as they were" do
      {root, env} = staged_repo("vf_commit_cm2_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      runner = {Recorder, {self(), Fake.failing(2, "boom")}}

      assert {:error, {:refused, "agent fake exited with 2: boom"}} =
               Action.run(action(runner: runner), cx)

      assert head(root) == parent
      assert TestRepo.git!(root, ["diff", "--cached", "--name-only"]) == "lib/a.ex"
      assert notes(root, env) == {:ok, nil}
    end

    # CM-3: a subject of 73 characters is refused by the validation, and it is not truncated.
    test "CM-3: a subject of 73 characters is refused, and not truncated" do
      {root, env} = staged_repo("vf_commit_cm3_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])
      subject = String.duplicate("a", 73)

      runner = {Recorder, {self(), Fake.replying(subject)}}

      assert {:error, {:refused, message}} = Action.run(action(runner: runner), cx)
      assert message =~ "longer than 72 characters; the message is not truncated"
      assert head(root) == parent
    end

    # CM-4 (I1): with -m and an agent both set, the human message is used and the agent is not called.
    test "CM-4: with -m and an agent set, the human message is used and no agent is called (I1)" do
      {root, env} = staged_repo("vf_commit_cm4_")
      cx = Support.cx(root, env, ["commit", "-m", "human words"])

      assert {:ok, :pass, cx} = Action.run(action(message: "human words"), cx)

      assert Fake.last_prompt() == nil
      refute_received {:spec, _spec}
      refute_received {:asked, _question}
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "human words"
      assert [%{message_source: "human"}] = Support.commit_events(cx)
    end

    # CM-5 (I1): a no at consent sends nothing, and calls no agent.
    test "CM-5: a no at consent exits 2 with nothing sent, and the agent is not called (I1)" do
      {root, env} = staged_repo("vf_commit_cm5_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:refused, message}} = Action.run(action(confirm: asking(false)), cx)
      assert message =~ "no consent to send the diff to the fake agent"
      assert Fake.last_prompt() == nil
      refute_received {:spec, _spec}
      assert head(root) == parent
    end

    # CM-6 (I3): an agent set from the repository layer is ignored, so no agent is called and -m is needed.
    test "CM-6: an agent set in the repository layer is ignored: no agent call, and no message is refused (I3)" do
      {root, env} = staged_repo("vf_commit_cm6_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      policy = %{
        cx.policy
        | values: Map.put(cx.policy.values, "commit.message.agent", {:str, "claude"}),
          sources: Map.put(cx.policy.sources, "commit.message.agent", :repo)
      }

      assert {:error, {:usage, message}} = Action.act(%{cx | policy: policy})
      assert message == "no message: pass -m or set commit.message.agent"
      assert head(root) == parent
      refute_received {:asked, _question}
      assert Action.agent_key_allowed(:repo) == false
    end

    # CM-7: a no at review exits 2, with no commit, no note and no commit event.
    test "CM-7: a no at review exits 2, with no commit, no note and no commit event" do
      {root, env} = staged_repo("vf_commit_cm7_")
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      answers = fn question -> not String.starts_with?(question, "Commit this message") end

      assert {:error, {:refused, message}} = Action.run(action(confirm: answers), cx)
      assert message =~ "nothing was committed"
      assert head(root) == parent
      assert notes(root, env) == {:ok, nil}
      assert Support.commit_events(cx) == []
    end

    # CM-8: -y skips the review, and the consent is still asked.
    test "CM-8: -y skips the review, and consent is still asked" do
      {root, env} = staged_repo("vf_commit_cm8_")
      cx = Support.cx(root, env, ["commit", "-y"])

      assert {:ok, :pass, _cx} = Action.run(action(yes: true), cx)

      assert_received {:asked, consent}
      assert consent =~ "to the fake agent"
      refute_received {:asked, "Commit this message" <> _review}
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "feat: add x"
    end

    # CM-9: non-interactive, with no -y and an agent set: consent is in the user config, and the review
    # cannot be asked, so the refusal names -y.
    test "CM-9: non-interactive, without -y, the review is refused and the message names -y" do
      {root, env} = staged_repo("vf_commit_cm9_")
      Support.namespaced!(root, env, %{"commit" => %{"message" => %{"assume_consent" => true}}})
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:refused, message}} = Action.run(action(confirm: fn _q -> false end), cx)
      assert message =~ "-y"
      assert head(root) == parent
    end

    # CM-10: non-interactive, with assume_consent in the user config and -y: the commit is made.
    test "CM-10: non-interactive, with assume_consent in the user config and -y, the commit is made" do
      {root, env} = staged_repo("vf_commit_cm10_")
      Support.namespaced!(root, env, %{"commit" => %{"message" => %{"assume_consent" => true}}})
      cx = Support.cx(root, env, ["commit", "-y"])

      assert {:ok, :pass, cx} = Action.run(action(yes: true, confirm: fn _q -> false end), cx)
      assert [%{message_source: "agent:fake"}] = Support.commit_events(cx)
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "feat: add x"
    end

    # CM-11: nothing staged is refused before anything runs.
    test "CM-11: nothing staged exits 2 with \"nothing staged\", at preflight and in the run" do
      {root, env} = Support.repo("vf_commit_cm11_")
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:usage, "nothing staged"}} = Action.preflight(cx)
      assert {:error, {:usage, "nothing staged"}} = Action.run(action(), cx)
      refute_received {:spec, _spec}
    end

    # CM-12 (I1): a blocked gate exits 1 before any agent call.
    test "CM-12: a blocked gate stops the run before any agent call (I1)" do
      {root, env} = staged_repo("vf_commit_cm12_", %{"vf-check" => 1, "vf-test" => 0})
      parent = head(root)
      cx = Support.cx(root, env, ["commit"])

      assert {:ok, {:blocked, "check-failed"}, cx} = Action.run(action(), cx)
      assert Support.output(cx) =~ "FAIL check: vf-check exited 1"
      assert Fake.last_prompt() == nil
      refute_received {:spec, _spec}
      assert head(root) == parent
    end

    # CM-13 (I5): the branch moves between the commit object and the ref update. Nothing is recorded, the
    # index is unchanged, and the run exits 3 with the command to run again.
    test "CM-13: a branch that moved during the commit exits 3, records nothing, and names the command to run again" do
      {root, env} = staged_repo("vf_commit_cm13_")
      cx = Support.cx(root, env, ["commit"], Backend)

      Backend.hook(:ref_update, fn [_tx, reference | _rest] ->
        if String.starts_with?(reference, "refs/heads/"),
          do: send(self(), {:moved, move_branch!(root)})

        :continue
      end)

      assert {:ok, :stopped, cx} = Action.run(action(), cx)
      assert_received {:moved, moved}
      assert Support.output(cx) =~ "moved during the commit"
      assert Support.output(cx) =~ "Run vf commit again."
      assert head(root) == moved
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "moved elsewhere"
      assert TestRepo.git!(root, ["diff", "--cached", "--name-only"]) == "lib/a.ex"
      assert notes(root, env) == {:ok, nil}
      assert Support.commit_events(cx) == []
    end

    # CM-14 (I2, I4): the committed message is the validated message, for each output that is accepted.
    # This is a table of hard outputs, not a StreamData property (stream_data is not fetched in this build).
    test "CM-14: the committed message always equals the validated message (I2, I4)" do
      outputs = [
        "```\nfeat: fenced\n```\n",
        "\n\nfeat: blank lines around\n\n",
        "feat: crlf\r\n",
        "fix: keep the body\n\nline one\nline two\n",
        "feat: a fence in the body\n\n```\ncode\n```\n",
        "docs(readme): exactly seventy-two characters, subject ending here ok"
      ]

      for {output, index} <- Enum.with_index(outputs) do
        {root, env} = staged_repo("vf_commit_cm14_#{index}_")
        cx = Support.cx(root, env, ["commit"])
        runner = {Recorder, {self(), Fake.replying(output)}}

        {:ok, :pass, cx} = Action.run(action(runner: runner), cx)

        {:ok, expected} = Agent.validate(output, 72, [])
        committed = TestRepo.git!(root, ["log", "-1", "--format=%B"])
        assert String.trim(committed) == String.trim(expected), inspect(output)
        assert [%{message_source: "agent:fake"}] = Support.commit_events(cx)
      end
    end
  end

  describe "the brief's cases: the diff cap and the argv guard" do
    # AG-8 and AG-9 (I3): a staged diff over 200 KB reaches the agent summarised, and no diff byte is in argv.
    test "a staged diff over the 200 KB cap is summarised for the agent, and no diff byte is in argv" do
      {root, env} = Support.repo("vf_commit_cap_")
      big = String.duplicate("+#{@marker} added line\n", 12_000)
      Support.stage!(root, "lib/big.ex", big)
      cx = Support.cx(root, env, ["commit"])

      assert {:ok, :pass, _cx} = Action.run(action(), cx)

      assert_received {:spec, spec}
      refute Enum.any?(spec.argv, &String.contains?(&1, @marker))
      assert spec.stdin =~ "summarised below by file facts only"
      assert spec.stdin =~ "- lib/big.ex (added, +12000 -0)"
      refute spec.stdin =~ @marker
    end

    test "a staged diff under the cap is sent in full" do
      {root, env} = Support.repo("vf_commit_cap_full_")
      Support.stage!(root, "lib/small.ex", String.duplicate("+#{@marker}\n", 1_000))
      cx = Support.cx(root, env, ["commit"])

      assert {:ok, :pass, _cx} = Action.run(action(), cx)

      assert_received {:spec, spec}
      refute spec.stdin =~ "summarised"
      assert spec.stdin =~ "--- begin diff ---"
      assert spec.stdin =~ "+#{@marker}"
    end
  end

  describe "preflight" do
    test "CM-preflight: a staged repository on a branch passes the preflight" do
      {root, env} = staged_repo("vf_commit_pre_")
      cx = Support.cx(root, env, ["commit"])

      assert {:ok, %Cx{}} = Action.preflight(cx)
    end

    test "the arguments are checked first: a bad argument is a usage error" do
      {root, env} = staged_repo("vf_commit_pre_args_")
      cx = Support.cx(root, env, ["commit", "--amend"])

      assert {:error, {:usage, "usage: vf commit [-m MESSAGE] [-y|--yes]"}} = Action.preflight(cx)
    end

    test "a detached HEAD is refused: a commit needs a branch" do
      {root, env} = staged_repo("vf_commit_pre_detached_")
      TestRepo.git!(root, ["checkout", "-q", "--detach"])
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:refused, "HEAD is detached: check out a branch to commit"}} =
               Action.preflight(cx)
    end

    test "a HEAD that cannot be read is refused, and the git words are named" do
      {root, env} = staged_repo("vf_commit_pre_head_")
      answer_branch_read({:error, {:failed, 128, "bad head\n"}})
      cx = Support.cx(root, env, ["commit"], Backend)

      assert {:error, {:refused, "could not read HEAD: git exited 128: bad head"}} =
               Action.preflight(cx)
    end

    test "a HEAD that cannot run its read is refused with the words for the failure" do
      {root, env} = staged_repo("vf_commit_pre_head_run_")
      answer_branch_read({:error, :interrupted})
      cx = Support.cx(root, env, ["commit"], Backend)

      assert {:error, {:refused, "could not read HEAD: git was interrupted"}} =
               Action.preflight(cx)
    end

    test "the staged changes that cannot be read are refused" do
      {root, env} = staged_repo("vf_commit_pre_staged_")
      Backend.hook(:numstat, fn _args -> {:return, {:error, {:failed, 128, "no index"}}} end)
      cx = Support.cx(root, env, ["commit"], Backend)

      assert {:error, {:refused, "could not read the staged changes: git exited 128: no index"}} =
               Action.preflight(cx)
    end
  end

  describe "run/2 failures" do
    test "a repository with no justfile cannot pass the gate, so the run is a usage error" do
      {root, env} = staged_repo("vf_commit_nojust_")
      File.rm!(Path.join(root, "justfile"))
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:usage, "no justfile in the repository"}} = Action.run(action(), cx)
    end

    test "a missing just is a missing tool, exit 127" do
      {root, env} = staged_repo("vf_commit_nojust_bin_")
      # The PATH keeps git and drops every directory that could hold a just.
      bin = Path.join(Path.dirname(root), "git-only-bin")
      File.mkdir_p!(bin)
      File.ln_s!(System.find_executable("git"), Path.join(bin, "git"))
      env = %{env | "PATH" => bin}
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:missing_tool, "just is not on PATH; install just"}} =
               Action.run(action(), cx)
    end

    test "the staged changes that cannot be read in the run are refused" do
      {root, env} = staged_repo("vf_commit_run_staged_")
      cx = Support.cx(root, env, ["commit"], Backend)
      Backend.hook(:numstat, fn _args -> {:return, {:error, :interrupted}} end)

      assert {:error, {:refused, "could not read the staged changes: git was interrupted"}} =
               Action.run(action(), cx)
    end

    test "a head that cannot be read in the run is refused" do
      {root, env} = staged_repo("vf_commit_run_head_")
      cx = Support.cx(root, env, ["commit"], Backend)
      answer_branch_read({:error, :interrupted})

      assert {:error, {:refused, "could not read HEAD: git was interrupted"}} =
               Action.run(action(), cx)
    end

    test "without -m and without an agent there is no message, and nothing is called" do
      {root, env} = staged_repo("vf_commit_nomsg_")
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:usage, "no message: pass -m or set commit.message.agent"}} =
               Action.run(action(agent: nil), cx)

      refute_received {:spec, _spec}
    end
  end

  describe "writing the commit" do
    test "a git failure in the index tree is named, and nothing moves" do
      {root, env} = staged_repo("vf_commit_w_tree_")
      parent = head(root)
      Backend.hook(:index_tree, fn _args -> {:return, {:error, {:failed, 1, "tree\n"}}} end)

      assert {:error, {:refused, "could not write the index tree: git exited 1: tree"}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert head(root) == parent
    end

    test "a branch that cannot be read is named, and nothing moves" do
      {root, env} = staged_repo("vf_commit_w_refs_")
      parent = head(root)
      Backend.hook(:refs, fn _args -> {:return, {:error, {:failed, 1, "refs\n"}}} end)

      assert {:error, {:refused, "could not read refs/heads/main: git exited 1: refs"}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert head(root) == parent
    end

    test "a signer that fails is named as an unsigned commit, and nothing moves" do
      {root, env} = staged_repo("vf_commit_w_sign_")
      parent = head(root)
      TestRepo.git!(root, ["config", "--local", "commit.gpgsign", "true"])
      TestRepo.git!(root, ["config", "--local", "gpg.format", "ssh"])
      TestRepo.git!(root, ["config", "--local", "user.signingkey", "/nonexistent/vf-key"])
      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:refused, message}} = Action.run(action(), cx)
      assert message =~ "could not make the commit: the commit was not signed"
      assert head(root) == parent
    end

    test "a patch id that cannot be read is named, and nothing moves" do
      {root, env} = staged_repo("vf_commit_w_patch_")
      parent = head(root)
      Backend.hook(:patch_id, fn _args -> {:return, {:error, {:failed, 1, "pid\n"}}} end)

      assert {:error, {:refused, "could not read the patch id: git exited 1: pid"}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert head(root) == parent
    end

    test "an attestation that cannot be staged is named, and nothing moves" do
      {root, env} = staged_repo("vf_commit_w_stage_")
      parent = head(root)
      Backend.hook(:notes_add, fn _args -> {:return, {:error, {:failed, 1, "note\n"}}} end)

      assert {:error, {:refused, message}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert message =~ "could not stage the attestation"
      assert head(root) == parent
    end

    test "a branch update that is refused is named, and the staged note is discarded" do
      {root, env} = staged_repo("vf_commit_w_update_")
      parent = head(root)

      Backend.hook(:ref_update, fn [_tx, reference | _rest] ->
        if String.starts_with?(reference, "refs/heads/"),
          do: {:return, {:error, {:failed, 1, "no update\n"}}},
          else: :continue
      end)

      assert {:error, {:refused, "could not move refs/heads/main: git exited 1: no update"}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert head(root) == parent
      assert notes(root, env) == {:ok, nil}
    end

    test "a ref transaction that does not commit is named when the branch did not move" do
      {root, env} = staged_repo("vf_commit_w_commit_")
      parent = head(root)

      Backend.hook(:ref_commit, fn [_tx, message] ->
        if String.starts_with?(message, "vf: commit "),
          do: {:return, {:error, {:failed, 1, "locked\n"}}},
          else: :continue
      end)

      assert {:error, {:refused, "could not move refs/heads/main: git exited 1: locked"}} =
               Action.run(action(), Support.cx(root, env, ["commit"], Backend))

      assert head(root) == parent
    end

    # The policy load refuses a repository with no commit, so the flow cannot reach this case. The write
    # itself takes a branch with no tip, and that is tested here with the policy of another repository.
    test "the write of a branch that has no tip creates the branch, with no parent" do
      {other, env} = staged_repo("vf_commit_orphan_policy_")
      {root, _env} = Support.repo("vf_commit_orphan_")
      TestRepo.git!(root, ["checkout", "-q", "--orphan", "fresh"])
      TestRepo.git!(root, ["rm", "-q", "-r", "--cached", "."])
      Support.stage!(root, "lib/a.ex", "x\n")
      cx = %{Support.cx(other, env, ["commit"]) | repo: Repo.new(root, env, Vf.Git.Wrapper)}

      assert {:ok, %{parent: nil}} = Write.land(cx, "fresh", "first")
      assert TestRepo.git!(root, ["rev-parse", "--abbrev-ref", "HEAD"]) == "fresh"
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "first"
    end
  end

  describe "act/1 under the policy of the repository" do
    test "a human message with no agent set is committed" do
      {root, env} = staged_repo("vf_commit_act_human_")
      cx = Support.cx(root, env, ["commit", "-m", "by hand"])

      assert {:ok, :pass, _cx} = Action.act(cx)
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "by hand"
    end

    test "an agent that has no message and no -m is refused: the claude stub does not build" do
      {root, env} = staged_repo("vf_commit_act_claude_")

      Support.namespaced!(root, env, %{
        "commit" => %{"message" => %{"agent" => "claude", "assume_consent" => true}}
      })

      cx = Support.cx(root, env, ["commit"])

      assert {:error, {:refused, "agent claude: the claude agent is not built in this build"}} =
               Action.act(cx)
    end

    test "an agent with no adapter in this build is refused when a message is needed from it" do
      {root, env} = staged_repo("vf_commit_act_copilot_")
      Support.namespaced!(root, env, %{"commit" => %{"message" => %{"agent" => "copilot"}}})

      assert {:error, {:refused, "commit-message agent copilot has no adapter in this build"}} =
               Action.act(Support.cx(root, env, ["commit"]))
    end

    test "an agent with no adapter does not stop a run that uses -m" do
      {root, env} = staged_repo("vf_commit_act_copilot_m_")
      Support.namespaced!(root, env, %{"commit" => %{"message" => %{"agent" => "copilot"}}})

      assert {:ok, :pass, _cx} = Action.act(Support.cx(root, env, ["commit", "-m", "by hand"]))
      assert TestRepo.git!(root, ["log", "-1", "--format=%s"]) == "by hand"
    end

    test "a bad argument is a usage error from act/1" do
      {root, env} = staged_repo("vf_commit_act_usage_")

      assert {:error, {:usage, "usage: vf commit [-m MESSAGE] [-y|--yes]"}} =
               Action.act(Support.cx(root, env, ["commit", "--bogus"]))
    end
  end

  describe "the callbacks and the agent keys" do
    test "the action is the commit: named commit, needs the repository, and mutates commit" do
      assert {Action.name(), Action.needs(), Action.mutation()} == {"commit", :repo, :commit}
    end

    test "I3: only the user and local layers may honour the agent keys" do
      assert Action.agent_key_allowed(:user)
      assert Action.agent_key_allowed(:local)
      refute Action.agent_key_allowed(:repo)
      refute Action.agent_key_allowed(:default)
      refute Action.agent_key_allowed(:dotenv)
      refute Action.agent_key_allowed(:runtime)
    end
  end
end
