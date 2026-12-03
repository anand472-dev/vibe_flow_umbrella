defmodule Vf.Git.Conformance.SigningTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{TestRepo, Wrapper}

  describe "commit_index_signed/4" do
    test "--no-gpg-sign makes an unsigned commit on the parent, and moves no ref" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")
      TestRepo.write!(root, "staged.txt", "staged\n")
      TestRepo.git!(root, ["add", "staged.txt"])

      assert {:ok, commit} =
               Wrapper.commit_index_signed(TestRepo.handle(root), head, "vf: unsigned", [
                 "--no-gpg-sign"
               ])

      assert TestRepo.oid!(root, "#{commit}^") == head
      refute TestRepo.git!(root, ["cat-file", "-p", commit]) =~ "gpgsig"
      assert TestRepo.oid!(root, "HEAD") == head
    end

    test "a nil parent and no flags make a root commit" do
      root = TestRepo.new()

      assert {:ok, commit} =
               Wrapper.commit_index_signed(TestRepo.handle(root), nil, "vf: root", [])

      assert TestRepo.git!(root, ["rev-list", "--parents", "-n", "1", commit]) == "#{commit}\n"
    end

    test "a signing flag runs the signer, so a key path that does not exist is a failed call with status 1" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")
      TestRepo.git!(root, ["config", "gpg.format", "ssh"])
      TestRepo.git!(root, ["config", "user.signingkey", Path.join(root, "missing.pub")])

      assert {:error, {:failed, 1, output}} =
               Wrapper.commit_index_signed(TestRepo.handle(root), head, "vf: x", ["-S"])

      assert output != ""
    end

    test "an unknown parent is a failed call" do
      root = TestRepo.new()
      missing = "0123456789abcdef0123456789abcdef01234567"

      assert {:error, {:failed, code, _output}} =
               Wrapper.commit_index_signed(TestRepo.handle(root), missing, "vf: bad", [
                 "--no-gpg-sign"
               ])

      assert code != 0
    end
  end

  describe "commit_signature/2" do
    test "reads N for a commit that is not signed" do
      root = TestRepo.new()

      assert {:ok, "N"} = Wrapper.commit_signature(TestRepo.handle(root), "HEAD")
    end

    test "an unknown commit is a failed call" do
      root = TestRepo.new()

      assert {:error, {:failed, code, _output}} =
               Wrapper.commit_signature(
                 TestRepo.handle(root),
                 "0123456789abcdef0123456789abcdef01234567"
               )

      assert code != 0
    end
  end
end
