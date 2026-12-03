defmodule Vf.Git.Conformance.ConfigTest do
  use ExUnit.Case, async: true

  alias Vf.Git.{TestRepo, Wrapper}

  describe "GT-1 config_get/2" do
    test "reads the local value of a key" do
      root = TestRepo.new()
      TestRepo.git!(root, ["config", "--local", "vf.commit.max-lines", "7"])

      assert {:ok, "7"} = Wrapper.config_get(TestRepo.handle(root), "vf.commit.max-lines")
    end

    test "a key that is not set is nil, not an error" do
      root = TestRepo.new()

      assert {:ok, nil} = Wrapper.config_get(TestRepo.handle(root), "vf.not.set")
    end

    test "a key with no section is a failed call, with git's message" do
      root = TestRepo.new()

      assert {:error, {:failed, 1, output}} = Wrapper.config_get(TestRepo.handle(root), "nosection")
      assert output =~ "does not contain a section"
    end

    test "outside a repository the local config cannot be read" do
      dir = TestRepo.not_a_repo!()

      assert {:error, {:failed, 128, _output}} = Wrapper.config_get(TestRepo.handle(dir), "vf.x")
    end
  end

  describe "GT-2 config_set/3" do
    test "writes the local value, and config_get reads it back" do
      root = TestRepo.new()
      handle = TestRepo.handle(root)

      assert :ok = Wrapper.config_set(handle, "vf.namespace", "acme")
      assert TestRepo.git!(root, ["config", "--local", "--get", "vf.namespace"]) == "acme\n"
      assert {:ok, "acme"} = Wrapper.config_get(handle, "vf.namespace")
    end

    test "a second write replaces the value, so one value is left" do
      root = TestRepo.new()
      handle = TestRepo.handle(root)

      assert :ok = Wrapper.config_set(handle, "vf.namespace", "first")
      assert :ok = Wrapper.config_set(handle, "vf.namespace", "second")
      assert TestRepo.git!(root, ["config", "--local", "--get-all", "vf.namespace"]) == "second\n"
    end

    test "outside a repository the write is a failed call" do
      dir = TestRepo.not_a_repo!()

      assert {:error, {:failed, 128, _output}} = Wrapper.config_set(TestRepo.handle(dir), "vf.x", "1")
    end
  end
end
