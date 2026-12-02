defmodule Vf.Git.WrapperTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{TestRepo, Wrapper}

  describe "root and head" do
    test "root is the top of the repository" do
      root = TestRepo.new()

      assert {:ok, top} = Wrapper.root(root)
      assert canonical(top) == canonical(root)
    end

    test "head of a branch names the branch" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "-b", "feature/x"])

      assert {:ok, %{branch: "feature/x", linked?: false, rebasing?: false}} = Wrapper.head(root)
    end

    test "head of a detached checkout has no branch" do
      root = TestRepo.new()
      TestRepo.git!(root, ["checkout", "-q", "--detach"])

      assert {:ok, %{branch: nil, linked?: false, rebasing?: false}} = Wrapper.head(root)
    end

    test "head of a linked worktree is linked" do
      root = TestRepo.new()
      TestRepo.git!(root, ["branch", "feature/y"])
      worktree = TestRepo.worktree!(root, "feature/y")

      assert {:ok, %{branch: "feature/y", linked?: true}} = Wrapper.head(worktree)
    end

    test "head during a stopped rebase reads the branch from head-name" do
      root = TestRepo.new()
      rebase = Path.join([root, ".git", "rebase-merge"])
      File.mkdir_p!(rebase)
      File.write!(Path.join(rebase, "head-name"), "refs/heads/feature/z\n")

      assert {:ok, %{branch: "feature/z", rebasing?: true}} = Wrapper.head(root)
    end

    test "a rebase directory without head-name falls back to the checked-out branch" do
      root = TestRepo.new()
      File.mkdir_p!(Path.join([root, ".git", "rebase-apply"]))

      assert {:ok, %{branch: "master", rebasing?: true}} = Wrapper.head(root)
    end

    test "head outside a repository is an error" do
      dir = TestRepo.tmp_path("vf_git_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, _reason} = Wrapper.head(dir)
    end
  end

  defp canonical(path) do
    {out, 0} = System.cmd("/bin/sh", ["-c", "pwd -P"], cd: path)
    String.trim(out)
  end

  describe "refs, config and files" do
    test "ref_tip resolves an existing ref" do
      root = TestRepo.new()

      assert {:ok, sha} = Wrapper.ref_tip(root, "refs/heads/master")
      assert sha =~ ~r/^[0-9a-f]{40}$/
    end

    test "ref_tip of a missing ref is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.ref_tip(root, "refs/heads/missing")
    end

    test "config_list returns the local entries whose names match" do
      root = TestRepo.new()
      TestRepo.git!(root, ["config", "--local", "vf.commit.max-lines", "7"])
      TestRepo.git!(root, ["config", "--local", "vf.namespace", "acme"])

      assert {:ok, entries} = Wrapper.config_list(root, "^vf\\.commit\\.")
      assert entries == [{"vf.commit.max-lines", "7"}]
    end

    test "config_list with no matching name is empty" do
      root = TestRepo.new()

      assert {:ok, []} = Wrapper.config_list(root, "^nothing-here\\.")
    end

    test "config_list outside a repository is an error" do
      dir = TestRepo.tmp_path("vf_git_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, _reason} = Wrapper.config_list(dir, "^vf\\.")
    end

    test "show_file reads a file at a ref, trimmed of surrounding whitespace" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "{\"a\": 1}\n")
      TestRepo.git!(root, ["add", "-A"])
      TestRepo.git!(root, ["commit", "-q", "-m", "policy"])

      assert {:ok, ~s({"a": 1})} = Wrapper.show_file(root, "refs/heads/master", ".vibeflow.json")
    end

    test "show_file of a missing file is an error" do
      root = TestRepo.new()

      assert {:error, _reason} = Wrapper.show_file(root, "refs/heads/master", "nope.json")
    end

    test "status reports the repository state" do
      root = TestRepo.new()

      assert {:ok, _status} = Wrapper.status(root)
    end
  end

  describe "callbacks not built in this build" do
    test "each one returns not_available, and never a fallback" do
      root = TestRepo.new()

      for result <- [
            Wrapper.ref_tx(root),
            Wrapper.notes_read(root, "refs/notes/vibeflow", "HEAD"),
            Wrapper.notes_list(root, "refs/notes/vibeflow"),
            Wrapper.patch_id(root, "HEAD"),
            Wrapper.notes_add(root, "refs/notes/vibeflow", "HEAD", "text")
          ] do
        assert {:error, {:not_available, message}} = result
        assert message =~ "not built in this build"
      end
    end
  end
end
