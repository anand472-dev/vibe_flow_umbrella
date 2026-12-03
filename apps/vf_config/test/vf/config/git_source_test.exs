defmodule Vf.Config.GitSourceTest do
  use ExUnit.Case, async: true

  alias Vf.Config.{GitSource, TestRepo}

  test "namespace_setting is the vf.namespace of .git/config, or nil" do
    root = TestRepo.new()
    assert GitSource.namespace_setting(Vf.Git.Wrapper, Vf.Git.Backend.handle(root)) == {:ok, nil}

    TestRepo.set_config!(root, "vf.namespace", "acme")
    assert GitSource.namespace_setting(Vf.Git.Wrapper, Vf.Git.Backend.handle(root)) == {:ok, "acme"}
  end

  test "local_pairs maps vf.* names to policy keys and leaves out the namespace" do
    root = TestRepo.new()
    TestRepo.set_config!(root, "vf.namespace", "acme")
    TestRepo.set_config!(root, "vf.commit.max-lines", "7")
    TestRepo.set_config!(root, "vf.commit.message.agent", "claude")

    assert {:ok, pairs} = GitSource.local_pairs(Vf.Git.Wrapper, Vf.Git.Backend.handle(root))
    assert Enum.sort(pairs) == [{"commit.max_lines", "7"}, {"commit.message.agent", "claude"}]
  end

  test "a git failure is a precondition error" do
    dir = TestRepo.tmp_path("vf_config_not_a_repo")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:error, {:precondition, message}} = GitSource.namespace_setting(Vf.Git.Wrapper, Vf.Git.Backend.handle(dir))
    assert message =~ "git config could not be read"

    assert {:error, {:precondition, message}} = GitSource.repo_policy(Vf.Git.Wrapper, Vf.Git.Backend.handle(dir))
    assert message =~ "git state could not be read"
  end

  test "repo_policy reads the working tree of a plain checkout" do
    root = TestRepo.new()
    TestRepo.write!(root, ".vibeflow.json", ~s({"namespace": "acme"}))

    assert {:ok, %{json: %{"namespace" => "acme"}}} = GitSource.repo_policy(Vf.Git.Wrapper, Vf.Git.Backend.handle(root))
  end
end
