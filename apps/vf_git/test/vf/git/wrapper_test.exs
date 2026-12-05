defmodule Vf.Git.WrapperTest do
  use ExUnit.Case, async: true
  alias Vf.TestRepo.Tmp

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Git.{Backend, TestRepo, Wrapper}

  @notes "refs/notes/vibeflow"

  describe "root and head" do
    test "root is the top of the repository" do
      root = TestRepo.new()

      assert {:ok, top} = Wrapper.root(h(root))
      assert canonical(top) == canonical(root)
    end

    test "head of a branch names the branch" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "-b", "feature/x"])

      assert {:ok, %{branch: "feature/x", linked?: false, rebasing?: false}} = Wrapper.head(h(root))
    end

    test "head of a detached checkout has no branch" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "--detach"])

      assert {:ok, %{branch: nil, linked?: false, rebasing?: false}} = Wrapper.head(h(root))
    end

    test "head of a linked worktree is linked" do
      root = TestRepo.new()
      TestRepo.git!(root, ["branch", "feature/y"])
      worktree = TestRepo.worktree!(root, "feature/y")

      assert {:ok, %{branch: "feature/y", linked?: true}} = Wrapper.head(h(worktree))
    end

    test "head during a stopped rebase reads the branch from head-name" do
      root = TestRepo.new()
      rebase = Path.join([root, ".git", "rebase-merge"])
      File.mkdir_p!(rebase)
      File.write!(Path.join(rebase, "head-name"), "refs/heads/feature/z\n")

      assert {:ok, %{branch: "feature/z", rebasing?: true}} = Wrapper.head(h(root))
    end

    test "a rebase directory without head-name falls back to the checked-out branch" do
      root = TestRepo.new()
      File.mkdir_p!(Path.join([root, ".git", "rebase-apply"]))

      assert {:ok, %{branch: "master", rebasing?: true}} = Wrapper.head(h(root))
    end

    test "head outside a repository is an error" do
      dir = TestRepo.tmp_path("vf_git_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, _reason} = Wrapper.head(h(dir))
    end
  end

  defp canonical(path) do
    {out, 0} = System.cmd("/bin/sh", ["-c", "pwd -P"], cd: path)
    String.trim(out)
  end

  describe "refs, config and files" do
    test "ref_tip resolves an existing ref" do
      root = TestRepo.new()

      assert {:ok, sha} = Wrapper.ref_tip(h(root), "refs/heads/master")
      assert sha =~ ~r/^[0-9a-f]{40}$/
    end

    test "ref_tip of a missing ref is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.ref_tip(h(root), "refs/heads/missing")
    end

    test "config_list returns the local entries whose names match" do
      root = TestRepo.new()
      TestRepo.git!(root, ["config", "--local", "vf.commit.max-lines", "7"])
      TestRepo.git!(root, ["config", "--local", "vf.namespace", "acme"])

      assert {:ok, entries} = Wrapper.config_list(h(root), "^vf\\.commit\\.")
      assert entries == [{"vf.commit.max-lines", "7"}]
    end

    test "config_list with no matching name is empty" do
      root = TestRepo.new()

      assert {:ok, []} = Wrapper.config_list(h(root), "^nothing-here\\.")
    end

    test "config_list outside a repository is an error" do
      dir = TestRepo.tmp_path("vf_git_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, _reason} = Wrapper.config_list(h(dir), "^vf\\.")
    end

    test "show_file reads a file at a ref, trimmed of surrounding whitespace" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "{\"a\": 1}\n")
      TestRepo.git!(root, ["add", "-A"])
      TestRepo.git!(root, ["commit", "-q", "-m", "policy"])

      assert {:ok, ~s({"a": 1})} = Wrapper.show_file(h(root), "refs/heads/master", ".vibeflow.json")
    end

    test "show_file of a missing file is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.show_file(h(root), "refs/heads/master", "nope.json")
    end

    test "status reports the repository state" do
      root = TestRepo.new()

      assert {:ok, _status} = Wrapper.status(h(root))
    end
  end

  describe "ref transactions" do
    test "creates, updates and deletes refs together" do
      root = TestRepo.new()
      first = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      second = add_commit(root, "second")

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", first, :absent)
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/b", first, :absent)
      assert :ok = Wrapper.ref_commit(tx, "vf: create two")
      assert TestRepo.git!(root, ["rev-parse", "refs/vf/a"]) |> String.trim() == first

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", second, first)
      {:ok, tx} = Wrapper.ref_delete(tx, "refs/vf/b", first)
      assert :ok = Wrapper.ref_commit(tx, "vf: move and delete")
      assert TestRepo.git!(root, ["rev-parse", "refs/vf/a"]) |> String.trim() == second
      assert {_out, 1} = System.cmd("git", ["-C", root, "rev-parse", "--verify", "-q", "refs/vf/b"])
    end

    test "an empty transaction is ok and writes nothing" do
      root = TestRepo.new()
      {:ok, tx} = Wrapper.ref_tx(h(root))

      assert :ok = Wrapper.ref_commit(tx, "vf: nothing")
    end

    test "a ref that is not at its expected value moves the transaction back, and no other ref changes" do
      root = TestRepo.new()
      first = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      second = add_commit(root, "second")
      TestRepo.git!(root, ["update-ref", "refs/vf/a", first])

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/b", first, :absent)
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", second, second)

      assert {:error, {:moved, "refs/vf/a"}} = Wrapper.ref_commit(tx, "vf: stale")
      assert {_out, 1} = System.cmd("git", ["-C", root, "rev-parse", "--verify", "-q", "refs/vf/b"])
    end

    test "creating a ref that already exists is moved" do
      root = TestRepo.new()
      first = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      TestRepo.git!(root, ["update-ref", "refs/vf/a", first])

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", first, :absent)

      assert {:error, {:moved, "refs/vf/a"}} = Wrapper.ref_commit(tx, "vf: create")
    end

    test "a delete at the wrong value is moved" do
      root = TestRepo.new()
      first = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      second = add_commit(root, "second")
      TestRepo.git!(root, ["update-ref", "refs/vf/a", first])

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_delete(tx, "refs/vf/a", second)

      assert {:error, {:moved, "refs/vf/a"}} = Wrapper.ref_commit(tx, "vf: delete")
    end

    test "a ref whose lock another process holds is :locked" do
      root = TestRepo.new()
      first = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      File.mkdir_p!(Path.join([root, ".git", "refs", "vf"]))
      File.write!(Path.join([root, ".git", "refs", "vf", "a.lock"]), "")

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", first, :absent)

      assert {:error, :locked} = Wrapper.ref_commit(tx, "vf: locked")
    end

    test "a value git cannot parse is a failed git call, with its output" do
      root = TestRepo.new()

      {:ok, tx} = Wrapper.ref_tx(h(root))
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/a", "not-a-sha", :absent)

      assert {:error, {:failed, code, output}} = Wrapper.ref_commit(tx, "vf: bad")
      assert code != 0
      assert output != ""
    end
  end

  describe "notes" do
    test "a note round trips: add, read, and list it against its commit" do
      root = TestRepo.new()
      head = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()

      assert :ok = Wrapper.notes_add(h(root), @notes, "HEAD", "hello")
      assert {:ok, "hello"} = Wrapper.notes_read(h(root), @notes, "HEAD")
      assert {:ok, [{^head, blob}]} = Wrapper.notes_list(h(root), @notes)
      assert blob =~ ~r/^[0-9a-f]{40}$/
    end

    test "a second add replaces the note" do
      root = TestRepo.new()

      :ok = Wrapper.notes_add(h(root), @notes, "HEAD", "first")
      assert :ok = Wrapper.notes_add(h(root), @notes, "HEAD", "second")
      assert {:ok, "second"} = Wrapper.notes_read(h(root), @notes, "HEAD")
    end

    test "a commit with no note reads as nil, even before the notes ref exists" do
      root = TestRepo.new()

      assert {:ok, nil} = Wrapper.notes_read(h(root), @notes, "HEAD")
      assert {:ok, []} = Wrapper.notes_list(h(root), @notes)
    end

    test "reading a note of a commit that does not exist is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.notes_read(h(root), @notes, "0123456789abcdef0123456789abcdef01234567")
    end
  end

  describe "patch ids" do
    test "the same change on two commits has the same patch id" do
      root = TestRepo.new()
      base = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
      change = add_commit(root, "change")
      {:ok, id} = Wrapper.patch_id(h(root), change)
      assert id =~ ~r/^[0-9a-f]{40}$/

      TestRepo.git!(root, ["checkout", "-q", "-b", "other", base])
      TestRepo.git!(root, ["cherry-pick", change])
      copy = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()

      assert {:ok, ^id} = Wrapper.patch_id(h(root), copy)
    end

    test "an empty commit has no patch id" do
      root = TestRepo.new()
      TestRepo.git!(root, ["commit", "-q", "--allow-empty", "-m", "empty"])

      assert {:ok, nil} = Wrapper.patch_id(h(root), "HEAD")
    end

    test "a commit that does not exist is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.patch_id(h(root), "no-such-commit")
    end
  end

  describe "tags" do
    test "tag_create makes an annotated tag on HEAD, with the message as its subject" do
      root = TestRepo.new()
      head = TestRepo.git!(root, ["rev-parse", "HEAD"])

      assert :ok = Wrapper.tag_create(h(root), "vf_cli-v0.1.0", "vf_cli 0.1.0")

      assert TestRepo.git!(root, ["cat-file", "-t", "refs/tags/vf_cli-v0.1.0"]) |> String.trim() == "tag"
      assert TestRepo.git!(root, ["rev-parse", "vf_cli-v0.1.0^{commit}"]) == head

      assert TestRepo.git!(root, ["tag", "--list", "--format=%(contents:subject)", "vf_cli-v0.1.0"])
             |> String.trim() == "vf_cli 0.1.0"
    end

    test "a tag that exists is git's error, and the tag does not move" do
      root = TestRepo.new()
      assert :ok = Wrapper.tag_create(h(root), "v1", "first")
      first = TestRepo.git!(root, ["rev-parse", "v1^{commit}"])
      add_commit(root, "second")

      assert {:error, {:failed, _code, _output}} = Wrapper.tag_create(h(root), "v1", "second")
      assert TestRepo.git!(root, ["rev-parse", "v1^{commit}"]) == first
    end
  end

  describe "the environment's PATH finds git (DR-I4)" do
    test "with a PATH that holds git, the calls run through it" do
      root = TestRepo.new()
      handle = Backend.handle(root, %{"PATH" => git_only_path()})

      assert {:ok, _top} = Wrapper.root(handle)
      assert {:ok, _sha} = Wrapper.ref_tip(handle, "HEAD")
    end

    test "with a PATH that holds no git, the calls fail, even though git is on the VM's PATH" do
      root = TestRepo.new()
      handle = Backend.handle(root, %{"PATH" => empty_path()})

      assert {:error, _reason} = Wrapper.root(handle)
      assert {:error, _reason} = Wrapper.ref_tip(handle, "HEAD")
    end

    test "a transaction and a patch id run git through the given PATH" do
      root = TestRepo.new()
      handle = Backend.handle(root, %{"PATH" => git_only_path()})
      head = TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()

      {:ok, tx} = Wrapper.ref_tx(handle)
      {:ok, tx} = Wrapper.ref_update(tx, "refs/vf/path", head, :absent)
      assert :ok = Wrapper.ref_commit(tx, "vf: through the given PATH")
      assert {:ok, _id} = Wrapper.patch_id(handle, "HEAD")
    end
  end

  # A directory whose only program is a link to the git on the VM's PATH.
  defp git_only_path do
    dir = Tmp.dir("vf_git_path_")
    File.mkdir_p!(dir)
    File.ln_s!(System.find_executable("git"), Path.join(dir, "git"))
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp empty_path do
    dir = Tmp.dir("vf_git_empty_")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    dir
  end

  defp h(path), do: Backend.handle(path)

  # Writes a file in a new commit on the current branch, and returns the commit id.
  defp add_commit(root, name) do
    File.write!(Path.join(root, name), name)
    TestRepo.git!(root, ["add", name])
    TestRepo.git!(root, ["commit", "-q", "-m", name])
    TestRepo.git!(root, ["rev-parse", "HEAD"]) |> String.trim()
  end
end
