defmodule Vf.Flow.IntegrateTest do
  # async: false, because the fake GitHub is the HTTP layer of the VM and the token is in the environment.
  use ExUnit.Case, async: false

  alias Vf.Flow.{Integrate, TestRepo}
  alias Vf.Git.Wrapper
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Pipeline.Cx
  alias Vf.Schema.{Actor, UUID}
  alias Vf.TestMock.FakeGitHub, as: Fake

  @token "tok-SECRET-integrate"
  @var "VF_FORGE_TOKEN"
  @remote "git@github.com:octo/vf.git"
  @api %{"forge.transport.integrate" => {:str, "api"}}

  setup do
    scratch = TestRepo.scratch()
    dir = TestRepo.rich(TestRepo.fresh(scratch, "integrate"))
    :ok = Wrapper.switch(TestRepo.handle(dir), "feature/x-y")
    :ok = TestRepo.set_config(dir, "remote.origin.url", @remote)

    fake = Fake.start()
    Fake.install(fake)
    System.put_env(@var, @token)

    on_exit(fn ->
      Fake.uninstall()
      Fake.stop(fake)
      System.delete_env(@var)
      System.delete_env("VF_TEST_OTHER_TOKEN")
    end)

    %{dir: dir, fake: fake}
  end

  defp run(dir, values \\ @api),
    do: TestRepo.run(Integrate, ["integrate"], dir, policy: TestRepo.policy(values))

  defp head(dir), do: TestRepo.tip(dir, "feature/x-y")

  defp attest!(dir, result) do
    ledger = %Ledger{root: dir, backend: Wrapper, env: %{}}
    commit = head(dir)
    {:ok, tree} = Wrapper.run(TestRepo.handle(dir), ["rev-parse", "#{commit}^{tree}"])

    attestation = %Attestation{
      v: 1,
      commit: commit,
      tree: String.trim(tree.stdout),
      actor: %Actor{kind: :unknown},
      gates: %GateResult{result: result},
      event_id: UUID.v7(),
      vf_version: "0.1.0"
    }

    {:ok, staged} = Ledger.stage_note(ledger, attestation)
    {:ok, tx} = Wrapper.ref_tx(TestRepo.handle(dir))
    {:ok, tx} = Ledger.write_in_tx(ledger, tx, staged)
    :ok = Wrapper.ref_commit(tx, "vf: attest")
  end

  describe "preflight" do
    test "an argument is a usage error, and nothing is recorded", %{dir: dir, fake: fake} do
      assert %{code: 2, err: err} =
               TestRepo.run(Integrate, ["integrate", "dev"], dir, policy: TestRepo.policy(@api))

      assert err == "vf integrate: integrate takes no arguments\n"
      assert TestRepo.last_batch() == nil
      assert Fake.requests(fake) == []
    end

    test "the cli transport, which is the default, is not available", %{dir: dir, fake: fake} do
      assert %{code: 2, err: err} = run(dir, %{})
      assert err == "vf integrate: the cli transport is not built in this build\n"
      assert TestRepo.last_batch() == nil
      assert Fake.requests(fake) == []
    end

    test "the wrapper transport refuses, and the message names the command key", %{dir: dir} do
      assert %{code: 2, err: err} = run(dir, %{"forge.transport" => {:str, "wrapper"}})
      assert err =~ "forge.transport.integrate"
    end

    test "a detached HEAD is refused", %{dir: dir} do
      :ok = Wrapper.detach(TestRepo.handle(dir), head(dir))

      assert %{code: 2, err: err} = run(dir)

      assert err ==
               "vf integrate: HEAD is detached or names no commit: check out the topic branch to integrate\n"
    end

    test "a branch that is not a topic of the flow is refused", %{dir: dir} do
      :ok = Wrapper.switch(TestRepo.handle(dir), "dev")

      assert %{code: 2, err: err} = run(dir)
      assert err == "vf integrate: dev is not a topic branch of the flow\n"
    end

    test "a repository with no origin remote is refused, and the message names it", %{dir: dir} do
      {:ok, _out} = Wrapper.run(TestRepo.handle(dir), ["config", "--unset", "remote.origin.url"])

      assert %{code: 2, err: err} = run(dir)
      assert err == "vf integrate: no remote named origin is configured\n"
    end

    test "a token that is not set is refused, and the message names the variable", %{
      dir: dir,
      fake: fake
    } do
      System.delete_env(@var)

      assert %{code: 2, err: err} = run(dir)
      assert err == "vf integrate: no forge token: set VF_FORGE_TOKEN\n"
      assert Fake.requests(fake) == []
    end

    test "a flavour with no adapter is refused, as unsupported", %{dir: dir} do
      assert %{code: 2, err: err} = run(dir, Map.put(@api, "forge.flavour", {:str, "gitlab"}))
      assert err == "vf integrate: no adapter is registered for gitlab\n"
    end

    test "the flavour the policy names, and the token variable it names, are used", %{
      dir: dir,
      fake: fake
    } do
      System.delete_env(@var)
      System.put_env("VF_TEST_OTHER_TOKEN", @token)
      attest!(dir, :pass)

      values =
        Map.merge(@api, %{
          "forge.flavour" => {:str, "github"},
          "forge.token_env" => {:str, "VF_TEST_OTHER_TOKEN"}
        })

      assert %{code: 1} = run(dir, values)
      assert Fake.pull_state(fake, 1) == "open"
    end
  end

  describe "the gate (D-gate-commit)" do
    test "a commit with no attestation is refused before the forge is asked", %{
      dir: dir,
      fake: fake
    } do
      assert %{code: 2, err: err} = run(dir)
      assert err == "vf integrate: the quality gate has not passed on #{head(dir)}\n"
      assert Fake.requests(fake) == []
    end

    test "an attestation that did not pass is refused too", %{dir: dir, fake: fake} do
      attest!(dir, :blocked)

      assert %{code: 2} = run(dir)
      assert Fake.requests(fake) == []
    end

    test "an attestation that cannot be read is a failure, and names the commit", %{
      dir: dir,
      fake: fake
    } do
      {:ok, _out} =
        Wrapper.run(TestRepo.handle(dir), [
          "notes",
          "--ref=vibeflow",
          "add",
          "-m",
          "not an attestation",
          head(dir)
        ])

      assert %{code: 2, err: err} = run(dir)
      assert err =~ "could not read the attestations of #{head(dir)}"
      assert Fake.requests(fake) == []
    end

    test "a HEAD on a branch with no commit yet is refused as having no commit", %{dir: dir} do
      {:ok, _out} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/feature/empty"])

      assert %{code: 2, err: err} = run(dir)

      assert err ==
               "vf integrate: HEAD is detached or names no commit: check out the topic branch to integrate\n"
    end
  end

  describe "the review request" do
    test "a passing gate opens the request into the topic's parent and waits for it", %{
      dir: dir,
      fake: fake
    } do
      attest!(dir, :pass)

      assert %{code: 1, out: out} = run(dir)

      assert out ==
               "review request 1 for feature/x-y into dev is open: approve it on the forge, then run vf integrate again\n"

      assert Fake.pull_state(fake, 1) == "open"

      assert [{"POST", post_url}, {"GET", get_url}, {"GET", reviews_url}] = Fake.requests(fake)
      assert post_url =~ "/pulls"
      assert get_url =~ "/pulls/1"
      assert reviews_url =~ "/pulls/1/reviews"
    end

    test "a second run finds the open request, and opens no other", %{dir: dir, fake: fake} do
      attest!(dir, :pass)
      assert %{code: 1} = run(dir)

      assert %{code: 1} = run(dir)
      assert Fake.pull_state(fake, 2) == nil
    end

    test "an approved request is refused, since the local integration is not built", %{
      dir: dir,
      fake: fake
    } do
      attest!(dir, :pass)
      assert %{code: 1} = run(dir)
      Fake.put_review(fake, 1, "alice", "APPROVED")

      assert %{code: 2, err: err} = run(dir)

      assert err ==
               "vf integrate: review request 1 is approved; the local integration is not built in this build\n"
    end

    test "a request with changes requested waits, and says so", %{dir: dir, fake: fake} do
      attest!(dir, :pass)
      assert %{code: 1} = run(dir)
      Fake.put_review(fake, 1, "alice", "CHANGES_REQUESTED")

      assert %{code: 1, out: out} = run(dir)
      assert out =~ "is changes requested"
    end
  end

  describe "verdict/4" do
    setup do
      %{cx: %Cx{output: []}, topic: %{branch: "feature/x-y", target: "dev"}}
    end

    test "a closed request is refused, and a request that has not been approved is awaited", %{
      cx: cx,
      topic: topic
    } do
      assert Integrate.verdict(cx, topic, %{id: 3}, :closed) ==
               {:error, {:refused, "review request 3 is closed: open a new one on the forge"}}

      assert {:ok, {:blocked, "review-pending"}, waited} =
               Integrate.verdict(cx, topic, %{id: 3}, :open)

      assert IO.iodata_to_binary(waited.output) =~
               "review request 3 for feature/x-y into dev is open"
    end

    test "an approved request is refused with not_available", %{cx: cx, topic: topic} do
      assert Integrate.verdict(cx, topic, %{id: 3}, :approved) ==
               {:error,
                {:not_available,
                 "review request 3 is approved; the local integration is not built in this build"}}
    end
  end
end
