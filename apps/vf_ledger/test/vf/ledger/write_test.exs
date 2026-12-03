defmodule Vf.LedgerWriteTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult, Staged, TestRepo}
  alias Vf.Schema.Actor

  # Each test gets its own directory under the run's root, removed when the VM stops.
  setup context do
    dir = Tmp.dir(context.test)
    File.mkdir_p!(dir)
    %{tmp_dir: dir}
  end

  # The wrapper, with `notes_add` refused as git would refuse it.
  defmodule RefusingAdd do
    @moduledoc false

    alias Vf.Git.Wrapper

    defdelegate notes_read(handle, notes_ref, commit), to: Wrapper
    defdelegate notes_list(handle, notes_ref), to: Wrapper
    defdelegate patch_id(handle, commit), to: Wrapper
    defdelegate ref_tx(handle), to: Wrapper
    defdelegate ref_update(tx, reference, new, old), to: Wrapper
    defdelegate ref_delete(tx, reference, old), to: Wrapper
    defdelegate ref_commit(tx, message), to: Wrapper
    defdelegate ref_tip(handle, ref), to: Wrapper
    defdelegate refs(handle, pattern), to: Wrapper

    def notes_add(_handle, _notes_ref, _commit, _text), do: {:error, :boom}
  end

  # The ledger of `dir`, on a backend that is the wrapper except that git refuses every note add.
  defp refusing(dir), do: %Ledger{root: dir, backend: RefusingAdd}

  # A repository with a branch `topic` at its HEAD. Returns the commit.
  defp repo(dir) do
    commit = TestRepo.init(dir)
    create_ref(dir, "refs/heads/topic", commit)
    commit
  end

  defp ledger(dir), do: %Ledger{root: dir, backend: Wrapper}

  defp handle(dir), do: Backend.handle(dir)

  defp empty_commit(dir, message), do: TestRepo.empty_commit(dir, message)

  # Creates `ref` at `commit`. The ref must not exist yet.
  defp create_ref(dir, ref, commit) do
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, ref, commit, :absent)
    :ok = Wrapper.ref_commit(tx, "vf test: create #{ref}")
  end

  # Moves `ref` to `commit`, from wherever it points now.
  defp move_ref(dir, ref, commit) do
    {:ok, old} = Wrapper.ref_tip(handle(dir), ref)
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, ref, commit, old)
    :ok = Wrapper.ref_commit(tx, "vf test: move #{ref}")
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

  defp staging_refs(dir) do
    {:ok, refs} = Wrapper.refs(handle(dir), "refs/notes/vf-tmp")
    Enum.map(refs, & &1.name)
  end

  # Lands a staged note in a transaction of its own: the notes ref and the staging ref only.
  defp land(dir, staged) do
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)
    Wrapper.ref_commit(tx, "land staged note")
  end

  test "L-2: a staged note lands with its branch and reads back", %{tmp_dir: dir} do
    base = repo(dir)
    change = empty_commit(dir, "b")
    attestation = attestation(change, "event-1", "0.1.0")

    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation)
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, "refs/heads/topic", change, base)
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)

    assert :ok = Wrapper.ref_commit(tx, "move topic")
    assert {:ok, ^change} = Wrapper.ref_tip(handle(dir), "refs/heads/topic")
    assert {:ok, [^attestation]} = Ledger.read(ledger(dir), change)
    assert {:ok, []} = Wrapper.refs(handle(dir), staged.ref)
    assert staging_refs(dir) == []
  end

  test "L-3: a branch that moved after staging refuses the landing, and discard removes the staged note (L-12)",
       %{tmp_dir: dir} do
    base = repo(dir)
    change = empty_commit(dir, "b")
    other = empty_commit(dir, "c")

    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))
    move_ref(dir, "refs/heads/topic", other)

    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    {:ok, tx} = Wrapper.ref_update(tx, "refs/heads/topic", change, base)
    {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, staged)

    assert {:error, {:moved, "refs/heads/topic"}} = Wrapper.ref_commit(tx, "move topic")
    assert {:ok, ^other} = Wrapper.ref_tip(handle(dir), "refs/heads/topic")
    assert {:ok, nil} = Ledger.tip(ledger(dir))
    assert {:ok, []} = Ledger.read(ledger(dir), change)

    assert :ok = Ledger.discard(ledger(dir), staged)
    assert staging_refs(dir) == []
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
    create_ref(dir, "refs/notes/vf-tmp/event-2", staged.commit)

    assert {:error, {:ref_tx, {:moved, "refs/notes/vf-tmp/event-2"}}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-2", "0.1.0"))

    assert {:ok, staged_commit} = Wrapper.ref_tip(handle(dir), "refs/notes/vf-tmp/event-2")
    assert staged_commit == staged.commit
  end

  test "a note that does not parse refuses staging, and leaves no staging ref", %{tmp_dir: dir} do
    repo(dir)
    change = empty_commit(dir, "b")
    assert :ok = Wrapper.notes_add(handle(dir), Ledger.notes_ref(), change, "not json")

    assert {:error, {:malformed, ^change}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))

    assert staging_refs(dir) == []
  end

  test "a commit the ledger cannot read refuses staging, and leaves no staging ref", %{
    tmp_dir: dir
  } do
    repo(dir)

    assert {:error, {:git, _}} =
             Ledger.stage_note(ledger(dir), attestation("not-a-commit", "event-1", "0.1.0"))

    assert staging_refs(dir) == []
  end

  test "a staging ref that already exists refuses the first staging and is left as it is", %{
    tmp_dir: dir
  } do
    base = repo(dir)
    change = empty_commit(dir, "b")
    create_ref(dir, "refs/notes/vf-tmp/event-1", base)

    assert {:error, {:ref_tx, {:moved, "refs/notes/vf-tmp/event-1"}}} =
             Ledger.stage_note(ledger(dir), attestation(change, "event-1", "0.1.0"))

    assert {:ok, ^base} = Wrapper.ref_tip(handle(dir), "refs/notes/vf-tmp/event-1")
  end

  test "a staged note with an invalid commit id is refused when the transaction commits", %{
    tmp_dir: dir
  } do
    repo(dir)
    {:ok, tx} = Wrapper.ref_tx(handle(dir))
    bad = %Staged{ref: "refs/notes/vf-tmp/x", commit: "short", old: nil}

    assert {:ok, tx} = Ledger.write_in_tx(ledger(dir), tx, bad)
    assert {:error, {:failed, _code, _output}} = Wrapper.ref_commit(tx, "land staged note")
  end

  test "a refused add of a first note leaves no staging ref", %{tmp_dir: dir} do
    repo(dir)
    change = empty_commit(dir, "b")

    assert {:error, {:git, :boom}} =
             Ledger.stage_note(refusing(dir), attestation(change, "event-1", "0.1.0"))

    assert staging_refs(dir) == []
  end

  test "a refused add of a second note removes the staging ref it made, and keeps the notes", %{
    tmp_dir: dir
  } do
    repo(dir)
    first = empty_commit(dir, "b")
    change = empty_commit(dir, "c")
    assert {:ok, staged} = Ledger.stage_note(ledger(dir), attestation(first, "event-1", "0.1.0"))
    assert :ok = land(dir, staged)
    assert {:ok, notes_tip} = Ledger.tip(ledger(dir))

    assert {:error, {:git, :boom}} =
             Ledger.stage_note(refusing(dir), attestation(change, "event-2", "0.1.0"))

    assert staging_refs(dir) == []
    assert {:ok, ^notes_tip} = Ledger.tip(ledger(dir))
  end
end
