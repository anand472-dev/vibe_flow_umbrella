defmodule Vf.Flow.IntegrateLocalTest do
  # async: false, because the fake GitHub is the HTTP layer of the VM and the token is in the environment.
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Integrate, TestRepo, Worktree}
  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Schema.{Actor, UUID}
  alias Vf.TestMock.FakeGitHub, as: Fake

  @token "tok-SECRET-land"
  @var "VF_FORGE_TOKEN"
  @remote "git@github.com:octo/vf.git"
  @api %{"forge.transport.integrate" => {:str, "api"}}
  @topic "feature/x-y"

  # The origin of the topic is a local bare repository, and the forge's URL is the GitHub one. The push
  # goes to `pushurl`, so the tests never reach the network.
  setup do
    scratch = TestRepo.scratch()
    dir = TestRepo.rich(TestRepo.fresh(scratch, "land"))
    bare = bare_remote(scratch)
    :ok = TestRepo.set_config(dir, "remote.origin.url", @remote)
    :ok = TestRepo.set_config(dir, "remote.origin.pushurl", bare)
    {:ok, %{status: 0}} = Wrapper.run(TestRepo.handle(dir), ["push", "origin", "dev", @topic])

    fake = Fake.start()
    Fake.install(fake)
    System.put_env(@var, @token)

    on_exit(fn ->
      Fake.uninstall()
      Fake.stop(fake)
      System.delete_env(@var)
    end)

    %{dir: dir, bare: bare, fake: fake, scratch: scratch}
  end

  defp bare_remote(scratch) do
    bare = Path.join(scratch, "remote.git")

    {:ok, %{status: 0}} =
      Wrapper.run(Backend.handle(scratch), ["init", "--bare", "--quiet", bare])

    bare
  end

  # The topic in its own worktree, one commit ahead of dev, with the main worktree on `main_branch`.
  defp linked!(dir, main_branch) do
    :ok = Wrapper.switch(TestRepo.handle(dir), main_branch)
    wt = Path.join(dir, ".wt/" <> @topic)
    :ok = Worktree.add(TestRepo.repo(dir), wt, @topic)
    _commit = TestRepo.commit_file(wt, "topic.txt", "topic work\n", "topic work")
    wt
  end

  defp run(dir, values \\ @api),
    do: TestRepo.run(Integrate, ["integrate"], dir, policy: TestRepo.policy(values))

  # Runs the action once, which opens the review request, and then approves that request.
  defp open_and_approve!(dir, fake) do
    assert %{code: 1} = run(dir)
    Fake.put_review(fake, 1, "alice", "APPROVED")
  end

  defp attest!(dir) do
    ledger = %Ledger{root: dir, backend: Wrapper, env: %{}}
    commit = TestRepo.tip(dir, @topic)
    {:ok, tree} = Wrapper.run(TestRepo.handle(dir), ["rev-parse", "#{commit}^{tree}"])

    attestation = %Attestation{
      v: 1,
      commit: commit,
      tree: String.trim(tree.stdout),
      actor: %Actor{kind: :unknown},
      gates: %GateResult{result: :pass},
      event_id: UUID.v7(),
      vf_version: "0.1.0"
    }

    {:ok, staged} = Ledger.stage_note(ledger, attestation)
    {:ok, tx} = Wrapper.ref_tx(TestRepo.handle(dir))
    {:ok, tx} = Ledger.write_in_tx(ledger, tx, staged)
    :ok = Wrapper.ref_commit(tx, "vf: attest")
  end

  # The commit of `branch` on the bare remote, or nil when it has none.
  defp remote_tip(bare, branch) do
    args = ["rev-parse", "--verify", "--quiet", "refs/heads/" <> branch]

    case Wrapper.run(Backend.handle(bare), args) do
      {:ok, %{status: 0, stdout: out}} -> String.trim(out)
      {:ok, %{status: 1}} -> nil
    end
  end

  describe "an approved request" do
    test "is merged into dev, dev is pushed, and the topic is cleaned up", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      head = TestRepo.tip(dir, @topic)

      assert %{code: 0, out: out} = run(wt)
      assert out == "integrated feature/x-y into dev: dev is at #{head}\n"

      assert TestRepo.tip(dir, "dev") == head
      assert remote_tip(bare, "dev") == head
      assert TestRepo.tip(dir, @topic) == nil
      assert remote_tip(bare, @topic) == nil
      refute File.exists?(wt)
      assert TestRepo.config(dir, "^gitflow\\.branch\\.#{@topic}\\.") == []
    end

    test "records the move of dev and the removal of the topic as one flow event", %{
      dir: dir,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      base = TestRepo.tip(dir, "dev")
      head = TestRepo.tip(dir, @topic)

      assert %{code: 0} = run(wt)

      flow = Enum.find(TestRepo.last_batch(), &(&1.kind == :flow))

      assert {:flow,
              %{
                op: :integrate,
                refs_changed: [
                  %{name: "refs/heads/dev", old: ^base, new: ^head},
                  %{name: "refs/heads/feature/x-y", old: ^head, new: nil}
                ]
              }} = flow.data
    end

    test "moves dev by a merge in the worktree that has dev checked out, so its files follow", %{
      dir: dir,
      fake: fake
    } do
      wt = linked!(dir, "dev")
      attest!(wt)
      open_and_approve!(wt, fake)
      head = TestRepo.tip(dir, @topic)

      assert %{code: 0} = run(wt)

      assert TestRepo.tip(dir, "dev") == head
      assert File.read!(Path.join(dir, "topic.txt")) == "topic work\n"
    end

    test "is refused when its worktree has changes, and nothing moves", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      File.write!(Path.join(wt, "dirty.txt"), "not committed\n")
      base = TestRepo.tip(dir, "dev")

      assert %{code: 2, err: err} = run(wt)

      assert err ==
               "vf integrate: feature/x-y has changes in its worktree: commit or discard them first\n"

      assert TestRepo.tip(dir, "dev") == base
      assert remote_tip(bare, "dev") == base
      assert File.exists?(wt)
    end

    test "is refused when dev cannot fast-forward to it, and nothing moves", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      base = TestRepo.tip(dir, "dev")
      moved = TestRepo.commit_on(dir, "dev", "dev moved on")
      head = TestRepo.tip(dir, @topic)

      assert %{code: 2, err: err} = run(wt)

      assert err ==
               "vf integrate: dev cannot fast-forward to feature/x-y: rule: only a fast-forward " <>
                 "moves dev, so feature/x-y must contain the commit of dev\n"

      assert TestRepo.tip(dir, "dev") == moved
      assert remote_tip(bare, "dev") == base
      assert TestRepo.tip(dir, @topic) == head
      assert File.exists?(wt)
    end

    test "is refused when dev does not exist, and nothing moves", %{dir: dir, fake: fake} do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      tip = TestRepo.tip(dir, "dev")
      {:ok, tx} = Wrapper.ref_tx(TestRepo.handle(dir))
      {:ok, tx} = Wrapper.ref_delete(tx, "refs/heads/dev", tip)
      :ok = Wrapper.ref_commit(tx, "test: remove dev")

      assert %{code: 2, err: err} = run(wt)
      assert err == "vf integrate: there is no branch dev\n"
      assert TestRepo.tip(dir, @topic) != nil
    end

    test "whose merge into dev fails stops with the git message, and changes nothing", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "dev")
      attest!(wt)
      open_and_approve!(wt, fake)
      File.write!(Path.join(dir, "topic.txt"), "untracked, so the merge would overwrite it\n")
      base = TestRepo.tip(dir, "dev")
      head = TestRepo.tip(dir, @topic)

      assert %{code: 1, out: out} = run(wt)
      assert out =~ "vf integrate: merge --ff-only failed"

      assert TestRepo.tip(dir, "dev") == base
      assert remote_tip(bare, "dev") == base
      assert TestRepo.tip(dir, @topic) == head
      assert File.exists?(wt)
    end

    test "whose push is rejected leaves dev moved locally, exits 1, and keeps the topic", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      base = TestRepo.tip(dir, "dev")
      ahead = TestRepo.commit_on(dir, "dev", "remote only")
      {:ok, %{status: 0}} = Wrapper.run(TestRepo.handle(dir), ["push", "origin", "dev"])
      :ok = TestRepo.update_ref(dir, "dev", base, ahead)
      head = TestRepo.tip(dir, @topic)

      assert %{code: 1, out: out} = run(wt)
      assert out =~ "vf integrate: push origin failed"

      assert TestRepo.tip(dir, "dev") == head
      assert remote_tip(bare, "dev") == ahead
      assert TestRepo.tip(dir, @topic) == head
      assert File.exists?(wt)
    end

    test "whose remote topic is missing stops the cleanup, exits 1, and keeps the local topic", %{
      dir: dir,
      bare: bare,
      fake: fake
    } do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)

      {:ok, %{status: 0}} =
        Wrapper.run(Backend.handle(bare), ["update-ref", "-d", "refs/heads/" <> @topic])

      head = TestRepo.tip(dir, @topic)

      assert %{code: 1, out: out} = run(wt)
      assert out =~ "vf integrate: push origin failed"

      assert TestRepo.tip(dir, "dev") == head
      assert remote_tip(bare, "dev") == head
      assert TestRepo.tip(dir, @topic) == head
      assert File.exists?(wt)
    end
  end

  describe "git failures in the approved run" do
    setup %{dir: dir, fake: fake} do
      wt = linked!(dir, "master")
      attest!(wt)
      open_and_approve!(wt, fake)
      %{wt: wt}
    end

    defp approved_cx(wt, rule, backend \\ FaultyBackend) do
      TestRepo.cx(wt, ["integrate"], fail: rule, backend: backend, policy: @api)
    end

    test "a failed listing of the worktrees stops before anything moves", %{wt: wt, dir: dir} do
      dev = TestRepo.tip(dir, "dev")

      assert {:error, {:failed, _message}} =
               TestRepo.act(Integrate, approved_cx(wt, FaultRules.callback(:worktrees)))

      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a failed ancestor check stops before anything moves", %{wt: wt} do
      assert {:error, {:failed, _message}} =
               TestRepo.act(Integrate, approved_cx(wt, FaultRules.callback(:is_ancestor)))
    end

    test "a failed read of dev stops before anything moves", %{wt: wt} do
      assert {:error, {:failed, _message}} =
               TestRepo.act(Integrate, approved_cx(wt, FaultRules.callback(:refs)))
    end

    test "a failed status of the topic's worktree stops before anything moves", %{
      wt: wt,
      dir: dir
    } do
      dev = TestRepo.tip(dir, "dev")

      assert {:error, {:failed, _message}} =
               TestRepo.act(Integrate, approved_cx(wt, FaultRules.run_error(["status"])))

      assert TestRepo.tip(dir, "dev") == dev
    end

    test "a failed ref transaction for dev exits 1 with the message, and pushes nothing", %{
      wt: wt,
      dir: dir,
      bare: bare
    } do
      dev = TestRepo.tip(dir, "dev")

      assert {:ok, {:error, :integrate}, cx} =
               TestRepo.act(Integrate, approved_cx(wt, FaultRules.callback(:ref_commit)))

      assert IO.iodata_to_binary(cx.output) =~ "vf integrate: "
      assert TestRepo.tip(dir, "dev") == dev
      assert remote_tip(bare, "dev") == dev
    end

    test "a failed key removal exits 1, after the topic's branch and worktree are gone", %{
      wt: wt,
      dir: dir
    } do
      rule = FaultRules.run_status(["config", "--local", "--unset-all"])

      assert {:ok, {:error, :integrate}, cx} = TestRepo.act(Integrate, approved_cx(wt, rule))

      assert IO.iodata_to_binary(cx.output) =~ "config --local failed"
      assert TestRepo.tip(dir, @topic) == nil
      refute File.exists?(wt)
    end
  end
end
