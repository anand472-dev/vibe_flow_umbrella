defmodule Vf.CLI.Tag.CreateTest do
  # Not async: the run captures standard error, which is one device shared by the whole VM.
  use ExUnit.Case

  import Vf.CLI.TagSupport
  import Vf.CLI.TestSupport

  alias Vf.CLI.{FakeFlowBackend, Tag.Create}
  alias Vf.TestRepo

  defp run(root), do: run_action(Create, ["tag"], root, env())

  defp tags(root), do: TestRepo.git!(root, ["tag", "--list"])

  test "each app gets its annotated tag on HEAD, with its message, and is printed as created" do
    root = umbrella(consistent())
    head = TestRepo.git!(root, ["rev-parse", "HEAD"])

    assert run(root) == {0, "created vf_cli-v0.1.0\ncreated vf_git-v0.1.0\n", ""}
    assert tags(root) == "vf_cli-v0.1.0\nvf_git-v0.1.0"

    for tag <- ["vf_cli-v0.1.0", "vf_git-v0.1.0"] do
      assert TestRepo.git!(root, ["cat-file", "-t", "refs/tags/#{tag}"]) == "tag"
      assert TestRepo.git!(root, ["rev-parse", "#{tag}^{commit}"]) == head
    end

    assert TestRepo.git!(root, ["tag", "--list", "--format=%(contents:subject)", "vf_cli-v0.1.0"]) ==
             "vf_cli 0.1.0"
  end

  test "a second run creates none, and each app is printed as exists" do
    root = umbrella(consistent())
    run(root)
    before = tags(root)

    assert run(root) == {0, "exists vf_cli-v0.1.0\nexists vf_git-v0.1.0\n", ""}
    assert tags(root) == before
  end

  test "a tag that exists is kept as it is, and only the missing one is created" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "vf_git-v0.1.0"])

    assert run(root) == {0, "created vf_cli-v0.1.0\nexists vf_git-v0.1.0\n", ""}
    assert TestRepo.git!(root, ["cat-file", "-t", "refs/tags/vf_git-v0.1.0"]) == "commit"
  end

  test "a failing check creates no tag, prints its FAIL lines, and exits 1" do
    root = umbrella(consistent())
    TestRepo.git!(root, ["tag", "vf_git-v0.2.0"])

    assert run(root) ==
             {1,
              "FAIL tags: vf_git-v0.2.0 names 0.2.0, but apps/vf_git/mix.exs at the tag says 0.1.0\n",
              ""}

    assert tags(root) == "vf_git-v0.2.0"
  end

  test "a repository that is not a Mix umbrella is exit 2, and creates nothing" do
    plain = TestRepo.copy(Path.join(tmp("plain"), "repo"))

    assert run(plain) == {2, "", "vf tag: not a Mix umbrella\n"}
    assert tags(plain) == ""
  end

  test "an argument is refused by the action with exit 2, and creates nothing" do
    root = umbrella(consistent())

    assert run_action(Create, ["tag", "--check"], root, env()) ==
             {2, "", "vf tag: usage: tag [--check]\n"}

    assert tags(root) == ""
  end

  test "a tag that git cannot write is exit 2, names the tag, and the tags before it stay" do
    root = umbrella(consistent())
    # Another process holds the lock of vf_git's tag. vf_cli's tag comes first, so it is made.
    write!(root, ".git/refs/tags/vf_git-v0.1.0.lock", "")

    assert {2, "", err} = run(root)
    assert err =~ ~r/^vf tag: git could not create the tag vf_git-v0.1.0: exit \d+: /
    assert tags(root) == "vf_cli-v0.1.0"
  end

  test "a backend that refuses the tag create is exit 2, and the message names the tag" do
    root = umbrella(consistent())
    Process.put(:failing, [:tag_create])

    assert {:error, {:failed, "git could not create the tag vf_cli-v0.1.0: :boom"}} =
             act_of(Create, ["tag"], root, env(), FakeFlowBackend)

    assert tags(root) == ""
  end
end
