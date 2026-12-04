defmodule Vf.Commit.DiffTest do
  use ExUnit.Case, async: true

  alias Vf.Commit.Agent.FileFact
  alias Vf.Commit.Diff
  alias Vf.Commit.Support
  alias Vf.Pipeline.Repo
  alias Vf.TestRepo

  setup do
    {root, env} = Support.repo("vf_commit_diff_")
    %{root: root, env: env}
  end

  defp repo(root, env, backend \\ Vf.Git.Wrapper), do: Repo.new(root, env, backend)

  # Makes the `run` hook answer `reply` on its second call only: the first call (the statuses) is real.
  defp answer_second_run(reply) do
    calls = :counters.new(1, [])

    Support.Backend.hook(:run, fn _args ->
      :counters.add(calls, 1, 1)
      if :counters.get(calls, 1) == 2, do: {:return, reply}, else: :continue
    end)
  end

  test "the staged diff lists each changed file with its status and line counts", %{
    root: root,
    env: env
  } do
    Support.stage!(root, "lib/new.ex", "one\ntwo\n")
    Support.stage!(root, "README.md", "hello\nmore\n")

    assert {:ok, diff} = Diff.staged(repo(root, env))

    assert diff.files == [
             %FileFact{path: "README.md", added: 1, deleted: 0, status: :modified},
             %FileFact{path: "lib/new.ex", added: 2, deleted: 0, status: :added}
           ]

    assert diff.added == 3
    assert diff.deleted == 0
    assert diff.diff =~ "+two"
    refute Diff.empty?(diff)
  end

  test "a deleted file has the deleted status", %{root: root, env: env} do
    Support.stage!(root, "gone.txt", "bye\n")
    TestRepo.git!(root, ["commit", "-q", "-m", "add gone"])
    TestRepo.git!(root, ["rm", "-q", "gone.txt"])

    assert {:ok, diff} = Diff.staged(repo(root, env))
    assert [%FileFact{path: "gone.txt", status: :deleted, added: 0, deleted: 1}] = diff.files
  end

  test "a binary file has no line counts, so it counts as 0 lines", %{root: root, env: env} do
    Support.stage!(root, "image.bin", <<0, 1, 2, 0, 255>>)

    assert {:ok, diff} = Diff.staged(repo(root, env))
    assert [%FileFact{path: "image.bin", added: 0, deleted: 0, status: :added}] = diff.files
  end

  test "with nothing staged the diff is empty", %{root: root, env: env} do
    assert {:ok, %Diff{files: [], diff: "", added: 0, deleted: 0} = diff} =
             Diff.staged(repo(root, env))

    assert Diff.empty?(diff)
  end

  test "a git failure while reading the numstat is named in the error", %{root: root, env: env} do
    Support.Backend.hook(:numstat, fn _args -> {:return, {:error, {:failed, 128, "bad"}}} end)

    assert Diff.staged(repo(root, env, Support.Backend)) == {:error, "git exited 128: bad"}
  end

  test "a status read that fails to run is named in the error", %{root: root, env: env} do
    Support.stage!(root, "a.txt", "a\n")
    Support.Backend.hook(:run, fn _args -> {:return, {:error, :interrupted}} end)

    assert Diff.staged(repo(root, env, Support.Backend)) == {:error, "git was interrupted"}
  end

  test "a status read that exits non-zero is named in the error", %{root: root, env: env} do
    Support.stage!(root, "a.txt", "a\n")

    Support.Backend.hook(:run, fn _args ->
      {:return, {:ok, %{status: 2, stdout: "", stderr: "no index"}}}
    end)

    assert Diff.staged(repo(root, env, Support.Backend)) == {:error, "git exited 2: no index"}
  end

  test "a diff text that fails to run is named in the error", %{root: root, env: env} do
    Support.stage!(root, "a.txt", "a\n")
    answer_second_run({:error, :interrupted})

    assert Diff.staged(repo(root, env, Support.Backend)) == {:error, "git was interrupted"}
  end

  test "a diff text that exits non-zero is named in the error", %{root: root, env: env} do
    Support.stage!(root, "a.txt", "a\n")
    answer_second_run({:ok, %{status: 3, stdout: "", stderr: "no text"}})

    assert Diff.staged(repo(root, env, Support.Backend)) == {:error, "git exited 3: no text"}
  end

  test "describe/1 names each git failure, and inspects anything else" do
    assert Diff.describe({:failed, 1, "out\n"}) == "git exited 1: out"
    assert Diff.describe({:spawn, "no git"}) == "no git"
    assert Diff.describe(:interrupted) == "git was interrupted"
    assert Diff.describe({:parse, "junk\n"}) == "git printed what could not be read: junk"
    assert Diff.describe({:not_available, "stub"}) == "stub"

    assert Diff.describe({:signing_failed, 128, "fatal\n"}) ==
             "the commit was not signed: git exited 128: fatal"

    assert Diff.describe({:other, 1}) == "{:other, 1}"
  end
end
