defmodule Vf.Ledger.CacheTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  alias Vf.Git.{Backend, Wrapper}
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, Cache, GateResult, Note, TestRepo}
  alias Vf.Schema.Actor

  # Each test gets its own directory under the run's root, removed when the VM stops.
  setup context do
    dir = Tmp.dir(context.test)
    File.mkdir_p!(dir)
    %{tmp_dir: dir}
  end

  # A repository with one commit. Returns its HEAD.
  defp repo(dir), do: TestRepo.init(dir)

  defp ledger(dir), do: %Ledger{root: dir, backend: Wrapper}

  defp empty_commit(dir, message), do: TestRepo.empty_commit(dir, message)

  defp note(dir, commit, text) do
    :ok = Wrapper.notes_add(Backend.handle(dir), Ledger.notes_ref(), commit, text)
  end

  defp attestation(commit, version, patch_id \\ nil) do
    %Attestation{
      v: 1,
      commit: commit,
      tree: String.duplicate("b", 40),
      patch_id: patch_id,
      actor: %Actor{kind: :human, human: "user:0123456789abcdef"},
      gates: %GateResult{result: :pass},
      event_id: "0191a5a1-0000-7000-8000-000000000002",
      vf_version: version
    }
  end

  defp store(dir, repo_id \\ "r:test") do
    Cache.open(Path.join([dir, "state", "attested.json"]), repo_id)
  end

  defp commit_a, do: String.duplicate("a", 40)
  defp commit_c, do: String.duplicate("c", 40)
  defp patch_p, do: String.duplicate("p", 40)

  test "L-8: upsert then lookup returns the row, and a commit with no row has none", %{
    tmp_dir: dir
  } do
    store = store(dir)
    attestation = attestation(commit_a(), "0.1.0", patch_p())

    assert :ok = Cache.upsert(store, attestation, "blob-1")

    assert {:ok, row} = Cache.lookup(store, commit_a())

    assert row == %{
             repo_id: "r:test",
             commit: commit_a(),
             patch_id: patch_p(),
             branch_instance: nil,
             result: :pass,
             lines: Note.encode(attestation),
             note_blob: "blob-1"
           }

    assert {:ok, nil} = Cache.lookup(store, commit_c())
  end

  test "a second upsert for a commit replaces its row", %{tmp_dir: dir} do
    store = store(dir)
    assert :ok = Cache.upsert(store, attestation(commit_a(), "0.1.0"), "blob-1")
    assert :ok = Cache.upsert(store, attestation(commit_a(), "0.2.0"), "blob-2")

    assert {:ok, row} = Cache.lookup(store, commit_a())
    assert row.lines == Note.encode(attestation(commit_a(), "0.2.0"))
    assert row.note_blob == "blob-2"
  end

  test "by_patch returns the rows with that patch id", %{tmp_dir: dir} do
    store = store(dir)
    assert :ok = Cache.upsert(store, attestation(commit_a(), "0.1.0", patch_p()), "b1")
    assert :ok = Cache.upsert(store, attestation(commit_c(), "0.1.0", patch_p()), "b2")

    assert :ok =
             Cache.upsert(store, attestation(String.duplicate("d", 40), "0.1.0", "q"), "b3")

    assert {:ok, rows} = Cache.by_patch(store, patch_p())
    assert Enum.sort(Enum.map(rows, & &1.commit)) == Enum.sort([commit_a(), commit_c()])
    assert {:ok, []} = Cache.by_patch(store, String.duplicate("z", 40))
  end

  test "delete removes the row, and deleting an absent row is fine", %{tmp_dir: dir} do
    store = store(dir)
    assert :ok = Cache.upsert(store, attestation(commit_a(), "0.1.0"), "b1")

    assert :ok = Cache.delete(store, commit_a())
    assert {:ok, nil} = Cache.lookup(store, commit_a())
    assert :ok = Cache.delete(store, commit_a())
  end

  test "one repository's writes keep the rows of another repository", %{tmp_dir: dir} do
    one = store(dir, "r:one")
    two = store(dir, "r:two")
    assert :ok = Cache.upsert(one, attestation(commit_a(), "0.1.0"), "b1")
    assert :ok = Cache.upsert(two, attestation(commit_c(), "0.1.0"), "b2")

    assert {:ok, one_row} = Cache.lookup(one, commit_a())
    assert one_row.commit == commit_a()
    assert {:ok, nil} = Cache.lookup(one, commit_c())
    assert {:ok, two_row} = Cache.lookup(two, commit_c())
    assert two_row.commit == commit_c()
  end

  test "a write leaves no temporary file behind", %{tmp_dir: dir} do
    store = store(dir)
    assert :ok = Cache.upsert(store, attestation(commit_a(), "0.1.0"), "b1")

    assert File.exists?(store.path)
    refute File.exists?(store.path <> ".tmp")
  end

  test "rebuild gives one row per commit, from the last attestation line of its note", %{
    tmp_dir: dir
  } do
    commit = repo(dir)
    first = attestation(commit, "0.1.0")
    second = attestation(commit, "0.2.0")
    note(dir, commit, Note.encode(first) <> "\n" <> Note.encode(second))

    assert :ok = Cache.rebuild(store(dir), ledger(dir))

    assert {:ok, [{^commit, blob}]} = Ledger.list(ledger(dir))
    assert {:ok, row} = Cache.lookup(store(dir), commit)
    assert row.lines == Note.encode(second)
    assert row.note_blob == blob
  end

  test "rebuild drops the rows of commits no longer in the ledger", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation(commit, "0.1.0")))
    store = store(dir)
    assert :ok = Cache.upsert(store, attestation(commit_c(), "0.1.0"), "old")

    assert :ok = Cache.rebuild(store, ledger(dir))
    assert {:ok, nil} = Cache.lookup(store, commit_c())
    assert {:ok, %{commit: ^commit}} = Cache.lookup(store, commit)
  end

  test "a note that does not parse fails the rebuild, and writes nothing", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, "not json")
    store = store(dir)

    assert {:error, {:malformed, ^commit}} = Cache.rebuild(store, ledger(dir))
    refute File.exists?(store.path)
  end

  test "missing lists the commits whose row is absent or built from another note", %{
    tmp_dir: dir
  } do
    first = repo(dir)
    second = empty_commit(dir, "b")
    note(dir, first, Note.encode(attestation(first, "0.1.0")))
    note(dir, second, Note.encode(attestation(second, "0.1.0")))
    store = store(dir)
    assert :ok = Cache.rebuild(store, ledger(dir))
    assert {:ok, pairs} = Ledger.list(ledger(dir))

    assert {:ok, []} = Cache.missing(store, pairs)

    assert :ok = Cache.delete(store, first)
    assert {:ok, [^first]} = Cache.missing(store, pairs)

    assert :ok = Cache.upsert(store, attestation(second, "0.1.0"), "stale-blob")
    assert {:ok, missing} = Cache.missing(store, pairs)
    assert Enum.sort(missing) == Enum.sort([first, second])
  end

  test "a document that is not JSON is malformed", %{tmp_dir: dir} do
    store = store(dir)
    File.mkdir_p!(Path.dirname(store.path))
    File.write!(store.path, "not json")

    assert {:error, {:malformed, path}} = Cache.lookup(store, commit_a())
    assert path == store.path
    assert {:error, {:malformed, _}} = Cache.upsert(store, attestation(commit_a(), "0.1.0"), "b")
  end

  test "a row with a result the ledger does not know is malformed, for lookup and by_patch", %{
    tmp_dir: dir
  } do
    store = store(dir)

    doc = %{
      "v" => 1,
      "repos" => %{
        "r:test" => %{
          commit_a() => %{
            "commit" => commit_a(),
            "patch_id" => patch_p(),
            "branch_instance" => nil,
            "result" => "maybe",
            "lines" => "",
            "note_blob" => "b"
          }
        }
      }
    }

    File.mkdir_p!(Path.dirname(store.path))
    File.write!(store.path, JSON.encode!(doc))

    assert {:error, {:malformed, _}} = Cache.lookup(store, commit_a())
    assert {:error, {:malformed, _}} = Cache.by_patch(store, patch_p())
  end

  test "a state path under a regular file is an I/O error on read", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "blocker"), "x")
    store = Cache.open(Path.join([dir, "blocker", "attested.json"]), "r:test")

    assert {:error, {:io, :enotdir}} = Cache.lookup(store, commit_a())
  end

  test "a state directory that cannot be written is an I/O error on write", %{tmp_dir: dir} do
    state = Path.join(dir, "state")
    File.mkdir_p!(state)
    File.chmod!(state, 0o500)
    on_exit(fn -> File.chmod!(state, 0o700) end)

    assert {:error, {:io, :eacces}} =
             Cache.upsert(store(dir), attestation(commit_a(), "0.1.0"), "b")
  end

  test "health reports missing cache rows when a cache is given, and not otherwise", %{
    tmp_dir: dir
  } do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation(commit, "0.1.0")))
    store = store(dir)
    assert :ok = Cache.rebuild(store, ledger(dir))

    assert {:ok, %{cache_rows_missing: []}} = Ledger.health(ledger(dir), cache: store)

    assert :ok = Cache.delete(store, commit)
    assert {:ok, %{cache_rows_missing: [^commit]}} = Ledger.health(ledger(dir), cache: store)

    assert {:ok, health} = Ledger.health(ledger(dir))
    refute Map.has_key?(health, :cache_rows_missing)
  end

  test "health reports an unreadable cache as a cache error, not as drift", %{tmp_dir: dir} do
    commit = repo(dir)
    note(dir, commit, Note.encode(attestation(commit, "0.1.0")))
    store = store(dir)
    File.mkdir_p!(Path.dirname(store.path))
    File.write!(store.path, "not json")

    assert {:error, {:cache, {:malformed, path}}} = Ledger.health(ledger(dir), cache: store)

    assert path == store.path
  end
end
