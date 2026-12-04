defmodule Vf.Forge.StubTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.{Capabilities, Forgejo, ForgeRepo, Gitea, GitHub, GitLab}

  # GitHub is built (Vf.Forge.GitHub), so it is not a stub.
  @stubs [Gitea, Forgejo, GitLab]

  # IF-6: every forge stub returns {:error, {:not_available, _}} for each callback that can
  # return an error, and refuses to open a handle, so the process exits 2 (R2).
  test "IF-6: each stub refuses every call that can fail, with not_available" do
    for stub <- @stubs do
      calls = [
        release_exists: fn -> stub.release_exists(:state, "v1") end,
        release_by_tag: fn -> stub.release_by_tag(:state, "v1") end,
        create_release: fn -> stub.create_release(:state, "v1", "notes") end,
        upload_asset: fn -> stub.upload_asset(:state, %{id: 1, tag: "v1"}, "a.bin", "x") end,
        protected_branches: fn -> stub.protected_branches(:state) end,
        create_pr: fn -> stub.create_pr(:state, "feature/x", "dev", "title") end,
        pr_state: fn -> stub.pr_state(:state, %{id: 1, source: "a", target: "b"}) end,
        open: fn ->
          stub.open(%ForgeRepo{host: "h", owner: "o", name: "n"}, :api, {:env_var, "X"})
        end
      ]

      for {name, call} <- calls do
        assert {:error, {:not_available, message}} = call.(), "#{inspect(stub)}.#{name}"
        assert message =~ "not built in this build"
      end
    end
  end

  test "IF-6: a stub's repo/1 raises, because no handle is ever made from a stub" do
    for stub <- @stubs do
      assert_raise RuntimeError, ~r/not built in this build/, fn -> stub.repo(:state) end
    end
  end

  test "the callbacks that have no error answer with values that are true for any build" do
    for stub <- @stubs do
      assert stub.flavour(:state) == stub.flavour()
      assert stub.notes_fetch_refspec(:state) == "+refs/notes/vibeflow:refs/notes/vibeflow"

      assert stub.capabilities(:state) == %Capabilities{
               releases: false,
               assets: false,
               protected_branches: false
             }
    end
  end

  test "each stub names the forge CLI it would use" do
    assert GitHub.cli() == {"gh", "2.93.0"}
    assert Gitea.cli() == {"tea", "0.16.0"}
    assert Forgejo.cli() == {"tea", "0.16.0"}
    assert GitLab.cli() == {"glab", "1.0.0"}
  end

  test "IF-6: the auth probe refuses with not_available" do
    for stub <- @stubs do
      assert stub.auth_probe(:state, "token") ==
               {:error,
                {:not_available, "the #{stub.flavour()} adapter is not built in this build"}}
    end
  end

  test "each stub serves its own flavour" do
    assert {Gitea.flavour(), Forgejo.flavour(), GitHub.flavour(), GitLab.flavour()} ==
             {:gitea, :forgejo, :github, :gitlab}
  end
end
