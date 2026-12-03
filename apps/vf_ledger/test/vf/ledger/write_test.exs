defmodule Vf.LedgerWriteTest do
  use ExUnit.Case, async: true

  alias Vf.Git.Backend
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult, Staged, TestGit}
  alias Vf.Schema.Actor

  @moduletag :tmp_dir

  defp git(dir, args), do: TestGit.git!(dir, args)

  # A repository with a branch `topic` at its HEAD. Returns the commit. The test backend runs git
  # with a fixed identity, so the repository needs no configuration of its own.
  defp repo(dir) do
    commit = TestGit.init_repo(dir)
    git(dir, ["branch", "topic"])
    commit
  end

  defp ledger(dir), do: %Ledger{root: dir, backend: TestGit}

  defp handle(dir), do: Backend.handle(dir)

  defp empty_commit(dir, message) do
    git(dir, ["commit", "-q", "--allow-empty", "-m", message])
    git(dir, ["rev-parse", "HEAD"])
  end

  defp attestation(commit, event_id, version) do
    %Attestation{
      v: 1,
      commit: commit,
      tree: String.duplicate("b", 40),
      actor: %Actor{kind: :human, human: "user:0123456789abcdef"},
      gates: %GateResult{result: :pass},
      event_id: event_id,
      vf_version: version
    }
  end

  defp staging_refs(dir), do: git(dir, ["for-each-ref", "refs/notes/vf-tmp"])

  # Lands a staged note in a transaction of its own: the notes ref and the staging ref only.
  defp land(dir, staged) do
    {:ok, tx} = TestGit.ref_tx(handle(dir))
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)
    TestGit.ref_commit(tx, "land staged note")
  end

  test "L-2: a staged note lands with its branch and reads back", %{tmp_dir: dir} do
    base = repo(dir)
    change = empty_commit(dir, "b")
    attestation = attestation(change, "event-1", "0.1.0")

    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation)
    {:ok, tx} = TestGit.ref_tx(handle(dir))
    {:ok, tx} = TestGit.ref_update(tx, "refs/heads/topic", change, base)
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)

    assert :ok = TestGit.ref_commit(tx, "move topic")
    assert {:ok, ^change} = TestGit.ref_tip(handle(dir), "refs/heads/topic")
    assert {:ok, [^attestation]} = Ledger.read(ledger(dir), change)
    assert {:ok, []} = TestGit.refs(handle(dir), staged.ref)
    assert staging_refs(dir) == ""
  end

  test "L-3: a branch that moved after staging refuses the landing, and discard removes the staged note (L-12)",
       %{tmp_dir: dir} do
    base = repo(dir)
    change = empty_commit(dir, "b")
    other = empty_commit(dir, "c")

    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))
    git(dir, ["update-ref", "refs/heads/topic", other])

    {:ok, tx} = TestGit.ref_tx(handle(dir))
    {:ok, tx} = TestGit.ref_update(tx, "refs/heads/topic", change, base)
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)

    assert {:error, {:moved, "refs/heads/topic"}} = TestGit.ref_commit(tx, "move topic")
    assert {:ok, ^other} = TestGit.ref_tip(handle(dir), "refs/heads/topic")
    assert {:ok, nil} = Ledger.tip(ledger(dir))
    assert {:ok, []} = Ledger.read(ledger(dir), change)

    assert :ok = Ledger.discard(ledger(dir), staged)
    assert staging_refs(dir) == ""
  end

  test "a second note on a commit keeps the first line and appends its own", %{tmp_dir: dir} do
    repo(dir)
    change = empty_commit(dir, "b")
    first = attestation(change, "event-1", "0.1.0")
    second = attestation(change, "event-2", "0.2.0")

    assert {:ok, staged_first} = Ledger.stage_note(ledger(dir), first)
    assert :ok = land(dir, staged_first)
    assert {:ok, staged_second} = Ledger.stage_note(ledger(dir), second)
    assert :ok = land(dir, staged_second)

    assert {:ok, [^first, ^second]} = Ledger.read(ledger(dir), change)
    assert {:ok, tip} = Ledger.tip(ledger(dir))
    assert tip == staged_second.commit
  end

  test "a staging ref that already exists refuses staging on a ledger with notes", %{tmp_dir: dir} do
    repo(dir)
    first = empty_commit(dir, "b")
    change = empty_commit(dir, "c")
    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation(first, "event-1", "0.1.0"))
    assert :ok = land(dir, staged)
    git(dir, ["update-ref", "refs/notes/vf-tmp/event-2", staged.commit])

    assert {:error, {:ref_tx, {:moved, "refs/notes/vf-tmp/event-2"}}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-2", "0.1.0"))

    assert {:ok, staged_commit} = TestGit.ref_tip(handle(dir), "refs/notes/vf-tmp/event-2")
    assert staged_commit == staged.commit
  end

  test "a note that does not parse refuses staging, and leaves no staging ref", %{tmp_dir: dir} do
    repo(dir)
    change = empty_commit(dir, "b")
    assert :ok = TestGit.notes_add(handle(dir), Ledger.notes_ref(), change, "not json")

    assert {:error, {:malformed, ^change}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))

    assert staging_refs(dir) == ""
  end

  test "a commit the ledger cannot read refuses staging, and leaves no staging ref", %{
    tmp_dir: dir
  } do
    repo(dir)

    assert {:error, {:git, _}} =
             Ledger.stage_note(ledger(dir), attestation("not-a-commit", "event-1", "0.1.0"))

    assert staging_refs(dir) == ""
  end

  test "a staging ref that already exists refuses the first staging and is left as it is", %{
    tmp_dir: dir
  } do
    base = repo(dir)
    change = empty_commit(dir, "b")
    git(dir, ["update-ref", "refs/notes/vf-tmp/event-1", base])

    assert {:error, {:ref_tx, {:moved, "refs/notes/vf-tmp/event-1"}}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))

    assert {:ok, ^base} = TestGit.ref_tip(handle(dir), "refs/notes/vf-tmp/event-1")
  end

  test "a staged note with an invalid commit id is refused when the transaction commits", %{
    tmp_dir: dir
  } do
    repo(dir)
    {:ok, tx} = TestGit.ref_tx(handle(dir))
    bad = %Staged{ref: "refs/notes/vf-tmp/x", commit: "short", old: nil}

    assert {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, bad)
    assert {:error, {:failed, _code, _output}} = TestGit.ref_commit(tx, "land staged note")
  end
end
