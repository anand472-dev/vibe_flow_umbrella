defmodule Vf.Git.Conformance.RefsTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{RefInfo, ReflogEntry, TestRepo, Wrapper}

  describe "GT-3 refs/2" do
    test "lists each ref under the pattern, with the commit it points to" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")
      TestRepo.git!(root, ["branch", "feature/a"])
      TestRepo.git!(root, ["tag", "v1"])

      assert {:ok, refs} = Wrapper.refs(TestRepo.handle(root), "refs/heads/")

      assert Enum.sort_by(refs, & &1.name) == [
               %RefInfo{name: "refs/heads/feature/a", oid: head},
               %RefInfo{name: "refs/heads/master", oid: head}
             ]
    end

    test "a pattern that matches no ref lists nothing" do
      root = TestRepo.new()

      assert {:ok, []} = Wrapper.refs(TestRepo.handle(root), "refs/vf/")
    end

    test "outside a repository is a failed call" do
      dir = TestRepo.not_a_repo!()

      assert {:error, {:failed, 128, _output}} = Wrapper.refs(TestRepo.handle(dir), "refs/heads/")
    end
  end

  describe "GT-4 reflog/3" do
    test "lists the entries of a reference, newest first, with the whole subject" do
      root = TestRepo.new()
      first = TestRepo.oid!(root, "HEAD")
      TestRepo.commit!(root, "second")
      second = TestRepo.oid!(root, "HEAD")

      assert {:ok, [newest, oldest]} = Wrapper.reflog(TestRepo.handle(root), "HEAD", nil)
      assert newest == %ReflogEntry{oid: second, selector: "HEAD@{0}", message: "commit: second"}
      assert oldest == %ReflogEntry{oid: first, selector: "HEAD@{1}", message: "commit (initial): init"}
    end

    test "a subject with no colon is kept whole" do
      root = TestRepo.new()
      TestRepo.git!(root, ["update-ref", "-m", "plain", "HEAD", "HEAD"])

      assert {:ok, [%ReflogEntry{message: "plain"} | _]} = Wrapper.reflog(TestRepo.handle(root), "HEAD", nil)
    end

    test "since keeps the entries made on or after the date" do
      date = "2001-01-01T00:00:00Z"
      root = TestRepo.new([{"GIT_AUTHOR_DATE", date}, {"GIT_COMMITTER_DATE", date}])
      TestRepo.commit!(root, "second")

      assert {:ok, [%ReflogEntry{message: "commit: second"}]} =
               Wrapper.reflog(TestRepo.handle(root), "HEAD", "2010-01-01")

      assert {:ok, [_newest, _oldest]} = Wrapper.reflog(TestRepo.handle(root), "HEAD", nil)
    end

    test "a reference that does not exist is a failed call" do
      root = TestRepo.new()

      assert {:error, {:failed, 128, _output}} = Wrapper.reflog(TestRepo.handle(root), "refs/heads/nope", nil)
    end
  end
end
