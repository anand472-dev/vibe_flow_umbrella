defmodule Vf.Forge.GitHubConformanceTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.{ForgeRepo, GitHub}
  alias Vf.TestMock.FakeGitHub

  # FG-7 and FG-8 (vf_interface §5.10), run against the GitHub adapter over the fake GitHub of
  # vf_test_mock. The handle's HTTP layer is the fake, so no request leaves the VM.
  setup do
    fake = FakeGitHub.start()
    on_exit(fn -> FakeGitHub.stop(fake) end)

    repo = %ForgeRepo{host: "github.com", port: nil, owner: "octo", name: "vf"}

    http = fn method, url, opts -> FakeGitHub.handle(fake, method, url, opts) end
    state = %GitHub{repo: repo, token: "tok", token_env: "VF_FORGE_TOKEN", http: http}

    %{fake: fake, state: state}
  end

  # FG-7: release_exists after create_release is true.
  test "FG-7: release_exists is false before create_release, and true after it", %{state: state} do
    assert GitHub.release_exists(state, "v1") == {:ok, false}
    assert {:ok, %{tag: "v1"}} = GitHub.create_release(state, "v1", "notes")
    assert GitHub.release_exists(state, "v1") == {:ok, true}
  end

  # FG-8: a second upload of the same asset name replaces the first, and both return {:ok, :ok}.
  test "FG-8: a second upload of the same asset name replaces the first", %{fake: fake, state: state} do
    {:ok, release} = GitHub.create_release(state, "v1", "notes")

    assert GitHub.upload_asset(state, release, "app.tar", ["first"]) == {:ok, :ok}
    assert GitHub.upload_asset(state, release, "app.tar", ["sec", "ond"]) == {:ok, :ok}
    assert FakeGitHub.asset(fake, "v1", "app.tar") == "second"
    assert FakeGitHub.assets(fake, "v1") == ["app.tar"]
  end
end
