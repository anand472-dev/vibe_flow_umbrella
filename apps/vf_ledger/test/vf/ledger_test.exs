defmodule Vf.LedgerTest do
  use ExUnit.Case, async: true

  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult, Note, TestGit}
  alias Vf.Schema.Actor

  @moduletag :tmp_dir

  defp git(dir, args), do: TestGit.git!(dir, args)

  # A repository with one commit. Returns its HEAD.
  defp repo(dir), do: TestGit.init_repo(dir)

  defp ledger(dir), do: %Ledger{root: dir, backend: TestGit}

  defp attestation(version) do
    %Attestation{
      v: 1,
      commit: String.duplicate("a", 40),
      tree: String.duplicate("b", 40),
      actor: %Actor{kind: :human, human: "user:0123456789abcdef"},
      gates: %GateResult{result: :pass},
      event_id: "0191a5a1-0000-7000-8000-000000000002",
      vf_version: version
    }
  end

  # Writes `text` as the note on `commit`, one line per `-m` (as git notes does).
  defp note(dir, commit, text) do
    git(dir, ["notes", "--ref", Ledger.notes_ref(), "add", "-f", "-m", text, commit])
  end

  test "L-9: tip and list are nil and empty on a repository with no notes", %{tmp_dir: dir} do
    repo(dir)

    assert {:ok, nil} = Ledger.tip(ledger(dir))
    assert {:ok, []} = Ledger.list(ledger(dir))
  end

  test "a note written by the encoder reads back as the attestation", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")))

    assert {:ok, [read_back]} = Ledger.read(ledger(dir), commit)
    assert read_back == attestation("0.1.0")
    assert {:ok, sha} = Ledger.tip(ledger(dir))
    assert sha =~ ~r/\A[0-9a-f]{40}\z/
    assert {:ok, [{^commit, _blob}]} = Ledger.list(ledger(dir))
  end

  test "L-6: a note with two lines reads as two attestations", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")))

    git(dir, [
      "notes",
      "--ref",
      Ledger.notes_ref(),
      "append",
      "-m",
      Note.encode(attestation("0.2.0")),
      commit
    ])

    assert {:ok, [first, second]} = Ledger.read(ledger(dir), commit)
    assert first.vf_version == "0.1.0"
    assert second.vf_version == "0.2.0"
  end

  test "a commit with no note has no attestations", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")))
    File.write!(Path.join(dir, "g.txt"), "b\n")
    git(dir, ["add", "g.txt"])
    git(dir, ["commit", "-q", "-m", "b"])
    other = git(dir, ["rev-parse", "HEAD"])

    assert {:ok, []} = Ledger.read(ledger(dir), other)
  end

  test "L-7: a malformed line makes the whole read {:malformed, commit} (I4)", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")) <> "\nnot json")

    assert {:error, {:malformed, ^commit}} = Ledger.read(ledger(dir), commit)
  end

  test "health reports the notes ref and the commits whose notes do not parse", %{tmp_dir: dir} do
    commit = repo(dir)

    assert {:ok, %{notes_ref_present: false, unparseable_notes: []}} = Ledger.health(ledger(dir))

    note(dir, commit, "not json")

    assert {:ok, %{notes_ref_present: true, unparseable_notes: [^commit]}} =
             Ledger.health(ledger(dir))
  end

  test "health is clean for a ledger whose notes all parse", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")))

    assert {:ok, %{notes_ref_present: true, unparseable_notes: []}} = Ledger.health(ledger(dir))
  end

  test "a git failure in a read is returned as an error, not as a bad note", %{tmp_dir: dir} do
    repo(dir)
    assert {:error, {:git, _}} = Ledger.read(ledger(dir), "not-a-commit")
  end

  test "a git failure in a tip is returned as an error, not as an absent notes ref", %{
    tmp_dir: dir
  } do
    assert {:error, {:git, _}} = Ledger.tip(ledger(Path.join(dir, "missing")))
  end

  test "a note whose blob is gone is a git failure, not a bad note", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation("0.1.0")))
    assert {:ok, [{^commit, blob}]} = Ledger.list(ledger(dir))

    File.rm!(
      Path.join([dir, ".git", "objects", binary_part(blob, 0, 2), binary_part(blob, 2, 38)])
    )

    assert {:error, {:git, _}} = Ledger.read(ledger(dir), commit)
    assert {:error, {:git, _}} = Ledger.health(ledger(dir))
  end

  test "a notes ref that points at no commit is a git error from list and health", %{tmp_dir: dir} do
    repo(dir)
    ref = Path.join([dir, ".git", "refs", "notes", "vibeflow"])
    File.mkdir_p!(Path.dirname(ref))
    File.write!(ref, "0000000000000000000000000000000000000001\n")

    assert {:error, {:git, _}} = Ledger.list(ledger(dir))
    assert {:error, {:git, _}} = Ledger.health(ledger(dir))
  end

  test "L-4: the patch id is the same after the commit moves onto a new parent", %{tmp_dir: dir} do
    commit = repo(dir)
    File.write!(Path.join(dir, "g.txt"), "b\n")
    git(dir, ["add", "g.txt"])
    git(dir, ["commit", "-q", "-m", "b"])
    change = git(dir, ["rev-parse", "HEAD"])
    assert {:ok, before} = Ledger.patch_id(ledger(dir), change)
    assert is_binary(before)

    git(dir, ["checkout", "-q", "--detach", commit])
    File.write!(Path.join(dir, "h.txt"), "x\n")
    git(dir, ["add", "h.txt"])
    git(dir, ["commit", "-q", "-m", "x"])
    git(dir, ["cherry-pick", change])
    moved = git(dir, ["rev-parse", "HEAD"])

    assert moved != change
    assert {:ok, ^before} = Ledger.patch_id(ledger(dir), moved)
  end

  test "L-5: an empty commit has no patch id", %{tmp_dir: dir} do
    repo(dir)
    git(dir, ["commit", "-q", "--allow-empty", "-m", "empty"])
    empty = git(dir, ["rev-parse", "HEAD"])

    assert {:ok, nil} = Ledger.patch_id(ledger(dir), empty)
  end

  test "a patch id for an unknown commit is a git error", %{tmp_dir: dir} do
    repo(dir)
    assert {:error, {:git, _}} = Ledger.patch_id(ledger(dir), "not-a-commit")
  end
end
