defmodule Vf.Git.GitDirsTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{GitDirs, TestRepo}

  test "parse gives the git directory and the common directory, from the two lines" do
    assert {:ok, %{git_dir: "/repo/.git/worktrees/one", common_dir: "/repo/.git"}} =
             GitDirs.parse("/repo/.git/worktrees/one\n/repo/.git\n")
  end

  test "parse accepts output with no trailing newline" do
    assert {:ok, %{git_dir: ".git", common_dir: ".git"}} = GitDirs.parse(".git\n.git")
  end

  test "parse refuses output that is not exactly two lines" do
    for output <- ["", ".git\n", ".git\n.git\n.git\n"] do
      assert {:error, {:parse, ^output}} = GitDirs.parse(output), inspect(output)
    end
  end

  test "read gives both directories of a repository, relative to its root" do
    root = TestRepo.new()

    assert {:ok, %{git_dir: ".git", common_dir: ".git"}} =
             GitDirs.read(config(root))
  end

  test "read is an error outside a repository" do
    dir = TestRepo.tmp_path("outside")
    File.mkdir_p!(dir)

    assert {:error, _reason} = GitDirs.read(config(dir))
  end

  defp config(dir), do: Git.Config.new(working_dir: dir, runner: Vf.Git.Runner, timeout: 30_000)
end
