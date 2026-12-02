defmodule Vf.Forge.WrapperTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.{Access, TestRepo, Wrapper}

  test "the remote URL is read from the remote's url key" do
    root = TestRepo.new("git@github.com:o/n.git")

    assert Wrapper.remote_url(%{path: root, remote: "origin"}) == {:ok, "git@github.com:o/n.git"}
  end

  test "a named remote other than origin is read" do
    root = TestRepo.new()
    TestRepo.set_remote!(root, "upstream", "https://gitlab.com/g/p.git")

    assert Wrapper.remote_url(%{path: root, remote: "upstream"}) == {:ok, "https://gitlab.com/g/p.git"}
  end

  test "a missing remote is a usage error that names it" do
    root = TestRepo.new()

    assert Wrapper.remote_url(%{path: root, remote: "origin"}) ==
             {:error, {:usage, "no remote named origin is configured"}}
  end

  test "a path that is not a repository gives a usage error" do
    dir = Path.join(System.tmp_dir!(), "vf_repo_not_a_repo_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    assert Wrapper.remote_url(%{path: dir, remote: "origin"}) == {:error, {:usage, "git config could not be read"}}
  end

  test "repo parses the remote into the repository it names" do
    root = TestRepo.new("https://forge.example.org:8443/o/n.git")

    assert {:ok, %Vf.Forge.ForgeRepo{host: "forge.example.org", port: 8443, owner: "o", name: "n"}} =
             Wrapper.repo(%{path: root, remote: "origin", hint: nil})
  end

  test "flavour detects the flavour from the host" do
    root = TestRepo.new("git@github.com:o/n.git")

    assert Wrapper.flavour(%{path: root, remote: "origin", hint: nil}) == {:ok, :github}
  end

  test "the policy hint overrides the host" do
    root = TestRepo.new("git@github.com:o/n.git")

    assert Wrapper.flavour(%{path: root, remote: "origin", hint: :gitea}) == {:ok, :gitea}
  end

  test "flavour of a remote that is not set is a usage error" do
    root = TestRepo.new()

    assert {:error, {:usage, _}} = Wrapper.flavour(%{path: root, remote: "origin", hint: nil})
  end

  test "an unparseable remote is a usage error from repo" do
    root = TestRepo.new("https://github.com/onlyone")

    assert {:error, {:usage, _}} = Wrapper.repo(%{path: root, remote: "origin", hint: nil})
  end

  test "the notes refspec is the fixed vibeflow refspec" do
    assert Wrapper.notes_fetch_refspec(%{}) == "+refs/notes/vibeflow:refs/notes/vibeflow"
  end

  test "every capability is false in this build (D-caps-off)" do
    assert Wrapper.capabilities(%{}) == %Vf.Forge.Capabilities{
             releases: false,
             assets: false,
             protected_branches: false
           }
  end

  test "through the diverting function, a git-level call runs on the wrapper and a release call is refused" do
    root = TestRepo.new("git@codeberg.org:o/n.git")
    state = %{path: root, remote: "origin", hint: nil}
    wrapper = %{wrapper: fn -> Wrapper.flavour(state) end}

    assert Access.divert("log", fn _ -> :wrapper end, :flavour, wrapper) == {:ok, :forgejo}

    assert {:error, {:not_available, _}} =
             Access.divert("release", fn _ -> :wrapper end, :create_release, wrapper)
  end
end
