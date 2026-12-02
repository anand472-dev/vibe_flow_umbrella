defmodule Vf.Forge.ConformanceTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.Fake

  # FG-7 to FG-10 apply to every adapter (vf_interface §5.10). The in-memory fake is the
  # adapter these cases are run against, because the stubs refuse every call.

  # FG-7: release_exists after create_release is true.
  test "FG-7: release_exists is true after create_release" do
    forge = Fake.start()

    assert {:ok, false} = Fake.release_exists(forge, "v1")
    assert {:ok, _ref} = Fake.create_release(forge, "v1", "notes")
    assert {:ok, true} = Fake.release_exists(forge, "v1")
  end

  # FG-8: uploading the same asset name twice has one defined behaviour: the second upload
  # replaces the first, and both report {:ok, :ok}.
  test "FG-8: a second upload of the same asset name replaces the first" do
    forge = Fake.start()
    {:ok, release} = Fake.create_release(forge, "v1", "notes")

    assert {:ok, :ok} = Fake.upload_asset(forge, release, "app.tar", ["first"])
    assert {:ok, :ok} = Fake.upload_asset(forge, release, "app.tar", ["sec", "ond"])
    assert Fake.asset(forge, "v1", "app.tar") == "second"
  end

  # FG-9: capabilities against the actual behaviour. A false capability returns unsupported.
  test "FG-9: a false capability makes the call unsupported, and the capability is reported false" do
    forge = Fake.start(releases: false, assets: false)

    assert %{releases: false, assets: false} = Fake.capabilities(forge)
    assert {:error, {:unsupported, _}} = Fake.release_exists(forge, "v1")
    assert {:error, {:unsupported, _}} = Fake.create_release(forge, "v1", "notes")
    assert {:error, {:unsupported, _}} = Fake.upload_asset(forge, %{tag: "v1"}, "a", ["x"])
  end

  test "FG-9: a true capability does not refuse the call" do
    forge = Fake.start()

    assert %{releases: true, assets: true, protected_branches: true} = Fake.capabilities(forge)
    assert {:ok, ["master"]} = Fake.protected_branches(forge)
  end

  # FG-10: create_pr, then pr_state before and after approval: :open, then :approved. The forge
  # has not merged the branch.
  test "FG-10: a review request is open until it is approved, and the forge never merges" do
    forge = Fake.start()

    assert {:ok, pr} = Fake.create_pr(forge, "feature/x", "dev", "Add x")
    assert {:ok, :open} = Fake.pr_state(forge, pr)

    Fake.approve(forge, pr.id)

    assert {:ok, :approved} = Fake.pr_state(forge, pr)
    assert Fake.merged(forge) == []
  end

  test "pr_state of an unknown request is a usage error" do
    forge = Fake.start()

    assert {:error, {:usage, _}} = Fake.pr_state(forge, %{id: 99})
  end

  test "release_by_tag finds the release of a tag, and is a usage error for an unknown tag" do
    forge = Fake.start()
    {:ok, _ref} = Fake.create_release(forge, "v2", "notes")

    assert {:ok, %{tag: "v2"}} = Fake.release_by_tag(forge, "v2")
    assert {:error, {:usage, _}} = Fake.release_by_tag(forge, "v9")
  end

  test "a second create_release for a tag is a usage error, and the first release is kept" do
    forge = Fake.start()
    {:ok, _ref} = Fake.create_release(forge, "v1", "first")

    assert {:error, {:usage, _}} = Fake.create_release(forge, "v1", "second")
    assert {:ok, true} = Fake.release_exists(forge, "v1")
  end

  test "an upload to a release that does not exist is a usage error" do
    forge = Fake.start()

    assert {:error, {:usage, _}} = Fake.upload_asset(forge, %{tag: "v7"}, "a", ["x"])
  end

  test "the fake reports its repository and its notes refspec" do
    forge = Fake.start()

    assert Fake.repo(forge).host == "forge.test"
    assert Fake.notes_fetch_refspec(forge) == "+refs/notes/vibeflow:refs/notes/vibeflow"
    assert Fake.flavour(forge) == :github
  end
end
