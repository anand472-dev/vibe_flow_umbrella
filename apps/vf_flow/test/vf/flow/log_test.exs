defmodule Vf.Flow.LogTest do
  use ExUnit.Case, async: false

  alias Vf.Flow.{FaultRules, FaultyBackend, Log, TestRepo}
  alias Vf.Git.Wrapper
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Schema.{Actor, UUID}

  setup do
    %{scratch: TestRepo.scratch()}
  end

  describe "FB-12" do
    test "log marks an attested commit with ✓ and an unattested one with ·, as the ledger reads them",
         %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "marks"))
      first = TestRepo.tip(dir, "dev")
      second = TestRepo.commit_on(dir, "dev", "second change")
      ledger = %Ledger{root: dir, backend: Wrapper, env: %{}}
      attest!(ledger, dir, first)

      assert {:ok, [_attestation]} = Ledger.read(ledger, first)
      assert {:ok, []} = Ledger.read(ledger, second)

      assert %{code: 0, out: out, err: ""} = TestRepo.run(Log, ["log"], dir)

      assert out == """
             dev against master
             · #{String.slice(second, 0, 7)} second change
             ✓ #{String.slice(first, 0, 7)} dev is one commit ahead
             """
    end

    test "log is read-only", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "readonly"))
      before = TestRepo.tip(dir, "dev")

      assert %{code: 0} = TestRepo.run(Log, ["log"], dir)

      assert TestRepo.tip(dir, "dev") == before
      assert Enum.map(TestRepo.last_batch(), & &1.kind) == [:trace]
    end
  end

  describe "refusals" do
    test "log of a detached HEAD is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "detached"))
      :ok = Wrapper.detach(TestRepo.handle(dir), TestRepo.tip(dir, "dev"))

      assert %{code: 2, err: err} = TestRepo.run(Log, ["log"], dir)
      assert err =~ "HEAD is detached"
    end

    test "log of master, which has no base, is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "master"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/master"])

      assert %{code: 2, err: err} = TestRepo.run(Log, ["log"], dir)
      assert err =~ "master has no base to log against"
    end

    test "log of a topic with no recorded base is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "nobase"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/feature/x-y"])

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), [
          "config",
          "--local",
          "--unset-all",
          "gitflow.branch.feature/x-y.base"
        ])

      assert %{code: 2, err: err} = TestRepo.run(Log, ["log"], dir)
      assert err =~ "feature/x-y has no base to log against"
    end

    test "log of a topic whose base does not exist is refused", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "ghostbase"))

      {:ok, %{status: 0}} =
        Wrapper.run(TestRepo.handle(dir), ["symbolic-ref", "HEAD", "refs/heads/feature/x-y"])

      TestRepo.set_config(dir, "gitflow.branch.feature/x-y.base", "ghost")

      assert %{code: 2, err: err} = TestRepo.run(Log, ["log"], dir)
      assert err =~ "branch ghost does not exist"
    end

    test "log takes no arguments, and a repository that vf init has not set up is refused", %{
      scratch: scratch
    } do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "args"))
      assert {:error, {:usage, _}} = TestRepo.act(Log, TestRepo.cx(dir, ["log", "x"]))

      plain = TestRepo.plain(TestRepo.fresh(scratch, "plain"))
      assert %{code: 2, err: err} = TestRepo.run(Log, ["log"], plain)
      assert err =~ "not initialized"
    end
  end

  describe "git and ledger failures are returned (inject)" do
    test "a failed HEAD read", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "head"))
      cx = TestRepo.cx(dir, ["log"], fail: FaultRules.callback(:head), backend: FaultyBackend)
      assert {:error, {:failed, _message}} = TestRepo.act(Log, cx)
    end

    test "a failed settings read", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "cfg"))

      cx =
        TestRepo.cx(dir, ["log"], fail: FaultRules.callback(:config_list), backend: FaultyBackend)

      assert {:error, {:failed, _message}} = TestRepo.act(Log, cx)
    end

    test "a failed branch read", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "refs"))
      cx = TestRepo.cx(dir, ["log"], fail: FaultRules.callback(:refs), backend: FaultyBackend)
      assert {:error, {:failed, _message}} = TestRepo.act(Log, cx)
    end

    test "a failed commit listing", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "range"))

      cx =
        TestRepo.cx(dir, ["log"], fail: FaultRules.callback(:log_range), backend: FaultyBackend)

      assert {:error, {:failed, _message}} = TestRepo.act(Log, cx)
    end

    test "a note that cannot be read", %{scratch: scratch} do
      dir = TestRepo.rich(TestRepo.fresh(scratch, "note"))

      cx =
        TestRepo.cx(dir, ["log"], fail: FaultRules.callback(:notes_read), backend: FaultyBackend)

      assert {:error, {:failed, message}} = TestRepo.act(Log, cx)
      assert message =~ "could not read the attestations"
    end
  end

  # Writes an attestation of `commit` to the ledger, the way the pipeline does: stage, join the ref
  # transaction, and commit it.
  defp attest!(ledger, dir, commit) do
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
end
