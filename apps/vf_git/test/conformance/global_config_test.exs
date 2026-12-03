defmodule Vf.Git.Conformance.GlobalConfigTest do
  # Not async: these tests write the global config, which every git process of the VM reads. Sync
  # modules run after the async ones, so no other test reads a value that these write.
  use ExUnit.Case

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Vf.Git.{TestRepo, Wrapper}

  # Writes a key to the global config, which test_helper.exs points at a temporary file, and removes it when
  # the test exits.
  defp set_global!(key, value) do
    {_out, 0} = System.cmd("git", ["config", "--global", key, value], stderr_to_stdout: true)
    on_exit(fn -> System.cmd("git", ["config", "--global", "--unset", key], stderr_to_stdout: true) end)
  end

  describe "GT-1 config_get/2 reads the effective config" do
    test "a value that is set only in the global config is read, in a repository" do
      root = TestRepo.new()
      set_global!("vf.global-only", "from-global")

      assert {:ok, "from-global"} = Wrapper.config_get(TestRepo.handle(root), "vf.global-only")
    end

    test "a local value wins over the global one" do
      root = TestRepo.new()
      set_global!("vf.shared-key", "from-global")
      TestRepo.git!(root, ["config", "--local", "vf.shared-key", "from-local"])

      assert {:ok, "from-local"} = Wrapper.config_get(TestRepo.handle(root), "vf.shared-key")
    end

    test "outside a repository, the global value is still read" do
      dir = TestRepo.not_a_repo!()
      set_global!("vf.outside-key", "from-global")

      assert {:ok, "from-global"} = Wrapper.config_get(TestRepo.handle(dir), "vf.outside-key")
    end
  end
end
