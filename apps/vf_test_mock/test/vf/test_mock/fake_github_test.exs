defmodule Vf.TestMock.FakeGitHubTest do
  # async: false, because install/1 sets the HTTP layer of the vf_repo application environment.
  use ExUnit.Case, async: false

  alias Vf.TestMock.FakeGitHub, as: Fake

  @api "https://api.github.com/repos/o/n"
  @uploads "https://uploads.github.com/repos/o/n"

  setup do
    fake = Fake.start()
    on_exit(fn -> Fake.stop(fake) end)
    %{fake: fake}
  end

  describe "releases" do
    test "a tag that has a release is found, and one that has none is 404", %{fake: fake} do
      id = Fake.put_release(fake, "v1")

      assert {:ok, 200, body} = Fake.handle(fake, :get, @api <> "/releases/tags/v1", [])
      assert JSON.decode!(body) == %{"id" => id, "tag_name" => "v1"}
      assert Fake.handle(fake, :get, @api <> "/releases/tags/v2", []) == {:ok, 404, "Not Found"}
    end

    test "a percent-encoded tag is decoded before it is looked up", %{fake: fake} do
      Fake.put_release(fake, "release/1")

      assert {:ok, 200, _body} = Fake.handle(fake, :get, @api <> "/releases/tags/release%2F1", [])
    end

    test "POST creates a release, and a second release of the tag is 422", %{fake: fake} do
      body = JSON.encode!(%{"tag_name" => "v3"})

      assert {:ok, 201, reply} = Fake.handle(fake, :post, @api <> "/releases", body: body)
      assert %{"id" => _id, "tag_name" => "v3"} = JSON.decode!(reply)
      assert {:ok, 422, _body} = Fake.handle(fake, :post, @api <> "/releases", body: body)
    end
  end

  describe "assets" do
    test "an upload is stored under its name, and a same-name upload is 422", %{fake: fake} do
      id = Fake.put_release(fake, "v1")
      url = @uploads <> "/releases/#{id}/assets?name=a.bin"

      assert {:ok, 201, _body} = Fake.handle(fake, :post, url, body: "bytes")
      assert Fake.asset(fake, "v1", "a.bin") == "bytes"
      assert Fake.assets(fake, "v1") == ["a.bin"]
      assert {:ok, 422, _body} = Fake.handle(fake, :post, url, body: "again")
    end

    test "an upload to a release that is not there is 404", %{fake: fake} do
      assert Fake.handle(fake, :post, @uploads <> "/releases/999/assets?name=b", body: "x") ==
               {:ok, 404, "Not Found"}
    end

    test "the list is the release's own assets, and DELETE removes one of them", %{fake: fake} do
      id = Fake.put_release(fake, "v1")
      Fake.put_release(fake, "v2")

      {:ok, 201, _} =
        Fake.handle(fake, :post, @uploads <> "/releases/#{id}/assets?name=a", body: "1")

      {:ok, 201, _} =
        Fake.handle(fake, :post, @uploads <> "/releases/#{id}/assets?name=b", body: "2")

      assert {:ok, 200, listing} = Fake.handle(fake, :get, @api <> "/releases/#{id}/assets", [])

      [%{"id" => asset_id, "name" => "a"}, %{"name" => "b"}] =
        Enum.sort_by(JSON.decode!(listing), & &1["name"])

      assert Fake.handle(fake, :delete, @api <> "/releases/assets/#{asset_id}", []) ==
               {:ok, 204, ""}

      assert Fake.assets(fake, "v1") == ["b"]

      assert Fake.handle(fake, :delete, @api <> "/releases/assets/#{asset_id}", []) ==
               {:ok, 404, "Not Found"}
    end

    test "the asset and the assets of a tag that is not there are nil and empty", %{fake: fake} do
      Fake.put_release(fake, "v1")

      assert Fake.asset(fake, "v1", "missing") == nil
      assert Fake.asset(fake, "v9", "a") == nil
      assert Fake.assets(fake, "v9") == []
    end
  end

  describe "pull requests" do
    test "POST opens a request, and a second open one for the same branches is 422", %{fake: fake} do
      body = JSON.encode!(%{"head" => "feature/x", "base" => "dev", "title" => "t"})

      assert {:ok, 201, reply} = Fake.handle(fake, :post, @api <> "/pulls", body: body)
      assert %{"number" => number, "state" => "open"} = JSON.decode!(reply)
      assert Fake.pull_state(fake, number) == "open"
      assert {:ok, 422, _body} = Fake.handle(fake, :post, @api <> "/pulls", body: body)
    end

    test "the open requests for a head that carries the owner, and a base, are listed", %{
      fake: fake
    } do
      number = Fake.put_pull(fake, "feature/x", "dev")
      Fake.put_pull(fake, "feature/x", "master")
      Fake.put_pull(fake, "feature/x", "dev", "closed")

      query = URI.encode_query(%{state: "open", head: "o:feature/x", base: "dev"})
      assert {:ok, 200, listing} = Fake.handle(fake, :get, @api <> "/pulls?" <> query, [])
      assert [%{"number" => ^number}] = JSON.decode!(listing)
    end

    test "GET returns a request by its number, and 404 for a number that is not there", %{
      fake: fake
    } do
      number = Fake.put_pull(fake, "feature/x", "dev")

      assert {:ok, 200, reply} = Fake.handle(fake, :get, @api <> "/pulls/#{number}", [])
      assert %{"number" => ^number, "state" => "open"} = JSON.decode!(reply)
      assert Fake.handle(fake, :get, @api <> "/pulls/999", []) == {:ok, 404, "Not Found"}
      assert Fake.pull_state(fake, 999) == nil
    end

    test "the reviews of a request are listed, in the order they were added", %{fake: fake} do
      number = Fake.put_pull(fake, "feature/x", "dev")
      Fake.put_review(fake, number, "alice", "CHANGES_REQUESTED")
      Fake.put_review(fake, number, "alice", "APPROVED")

      assert {:ok, 200, reviews} = Fake.handle(fake, :get, @api <> "/pulls/#{number}/reviews", [])

      assert [
               %{"user" => %{"login" => "alice"}, "state" => "CHANGES_REQUESTED"},
               %{"user" => %{"login" => "alice"}, "state" => "APPROVED"}
             ] = JSON.decode!(reviews)

      assert {:ok, 200, "[]"} =
               Fake.handle(fake, :get, @api <> "/pulls/#{number + 1}/reviews", [])
    end
  end

  describe "routing" do
    test "an unknown path or method is 404, and every call is recorded in order", %{fake: fake} do
      assert Fake.handle(fake, :patch, @api <> "/releases", []) == {:ok, 404, "Not Found"}
      assert Fake.handle(fake, :get, "https://api.github.com/user", []) == {:ok, 404, "Not Found"}

      assert Fake.requests(fake) == [
               {"PATCH", @api <> "/releases"},
               {"GET", "https://api.github.com/user"}
             ]
    end
  end

  describe "install/1 and uninstall/0" do
    test "install sets the HTTP layer of vf_repo, and uninstall removes it", %{fake: fake} do
      Fake.put_release(fake, "v1")

      Fake.install(fake)
      http = Application.get_env(:vf_repo, :forge_http)
      assert http.(:get, @api <> "/releases/tags/v1", []) |> elem(1) == 200

      Fake.uninstall()
      assert Application.get_env(:vf_repo, :forge_http) == nil
    end
  end
end
