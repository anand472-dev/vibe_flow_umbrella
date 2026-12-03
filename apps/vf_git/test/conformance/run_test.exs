defmodule Vf.Git.Conformance.RunTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{Backend, TestRepo, Wrapper}

  describe "GT-14 run/2" do
    test "returns git's status, and its standard output and standard error apart" do
      root = TestRepo.new()
      head = TestRepo.oid!(root, "HEAD")
      handle = TestRepo.handle(root)

      assert {:ok, %{status: 0, stdout: out, stderr: ""}} = Wrapper.run(handle, ["rev-parse", "HEAD"])
      assert String.trim(out) == head

      assert {:ok, %{status: 128, stdout: "", stderr: err}} = Wrapper.run(handle, ["show", "HEAD:missing.txt"])
      assert err =~ "missing.txt"
    end

    test "the PATH of the handle decides which git runs" do
      root = TestRepo.new()
      empty = TestRepo.tmp_path("vf_git_empty_path")
      File.mkdir_p!(empty)
      on_exit(fn -> File.rm_rf!(empty) end)

      handle = Backend.handle(root, %{"PATH" => empty})

      assert {:ok, %{status: 127}} = Wrapper.run(handle, ["rev-parse", "HEAD"])
    end

    test "a directory that does not exist is a spawn error" do
      handle = Backend.handle(TestRepo.tmp_path("vf_git_no_dir"))

      assert {:error, {:spawn, _message}} = Wrapper.run(handle, ["status"])
    end
  end
end
