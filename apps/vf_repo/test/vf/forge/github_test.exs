defmodule Vf.Forge.GitHubTest do
  # async: false, because the HTTP layer is set in the application environment.
  use ExUnit.Case, async: false

  alias Vf.Forge.{Api, Capabilities, ForgeRepo, GitHub, Registry}

  @token "ghp_SECRET_token_value"
  @var "VF_FORGE_TOKEN"
  @repo %ForgeRepo{host: "github.com", port: nil, owner: "octo", name: "vf"}
  @api "https://api.github.com/repos/octo/vf"
  @uploads "https://uploads.github.com/repos/octo/vf"

  # A scripted HTTP layer. Each call takes the next reply, and it sends the call to this process.
  defp state(replies) do
    {:ok, script} = Agent.start_link(fn -> replies end)
    test = self()

    http = fn method, url, opts ->
      send(test, {:http, method, url, opts})

      Agent.get_and_update(script, fn
        [reply | rest] -> {reply, rest}
        [] -> {{:error, {:transport, "the script has no reply left"}}, []}
      end)
    end

    %GitHub{repo: @repo, token: @token, token_env: @var, http: http}
  end

  defp open_state do
    {:ok, {GitHub, state}} = GitHub.open(@repo, :api, @token, token_env: @var)
    state
  end

  defp pull_reply(pull_state),
    do: {:ok, 200, JSON.encode!(%{"number" => 5, "state" => pull_state})}

  defp reviews(list) do
    entries =
      for {login, review_state} <- list do
        %{"user" => %{"login" => login}, "state" => review_state}
      end

    {:ok, 200, JSON.encode!(entries)}
  end

  describe "flavour and CLI" do
    test "the adapter serves github and names the gh binary and its minimum version" do
      assert GitHub.flavour() == :github
      assert GitHub.cli() == {"gh", "2.93.0"}
      assert GitHub.flavour(:state) == :github
    end
  end

  describe "open/4" do
    test "the handle holds the token that the caller passes, and the variable it names" do
      assert {:ok, {GitHub, state}} = GitHub.open(@repo, :api, @token, token_env: @var)
      assert state.token == @token
      assert state.token_env == @var
      assert state.repo == @repo
      assert is_function(state.http, 3)
    end

    test "inspect of the handle never shows the token (F-I3)" do
      {:ok, handle} = GitHub.open(@repo, :api, @token, token_env: @var)
      refute inspect(handle) =~ @token
    end

    test "the adapter reads no environment: a token in the variable is not used" do
      System.put_env(@var, @token)
      on_exit(fn -> System.delete_env(@var) end)

      assert GitHub.open(@repo, :api, nil, token_env: @var) ==
               {:error, {:auth, "no forge token: set VF_FORGE_TOKEN"}}
    end

    test "a missing or empty token is an auth error that names the variable, and not the token" do
      assert GitHub.open(@repo, :api, nil, token_env: @var) ==
               {:error, {:auth, "no forge token: set VF_FORGE_TOKEN"}}

      assert GitHub.open(@repo, :api, "", token_env: @var) ==
               {:error, {:auth, "no forge token: set VF_FORGE_TOKEN"}}

      assert GitHub.open(@repo, :api, nil, []) ==
               {:error, {:auth, "no forge token: set VF_FORGE_TOKEN"}}
    end

    test "every transport but api is not available, and the message names it" do
      for transport <- [:cli, :wrapper] do
        assert GitHub.open(@repo, transport, @token, token_env: @var) ==
                 {:error,
                  {:not_available,
                   "the #{transport} transport is not built for github in this build"}}
      end
    end

    test "an owner that is a path is a usage error, and a host other than github.com is unsupported" do
      assert {:error, {:usage, message}} =
               GitHub.open(%{@repo | owner: "octo/team"}, :api, @token, token_env: @var)

      assert message == "not a github repository: the owner is one name, not a path"

      assert {:error, {:unsupported, message}} =
               GitHub.open(%{@repo | host: "ghe.example.org"}, :api, @token, token_env: @var)

      assert message == "only github.com is built for github in this build"
    end

    test "the HTTP layer is the application environment's, or Vf.Forge.Api when it has none" do
      assert {:ok, {GitHub, state}} = GitHub.open(@repo, :api, @token, token_env: @var)
      assert state.http == (&Api.request/3)

      fake = fn _method, _url, _opts -> {:ok, 200, "{}"} end
      Application.put_env(:vf_repo, :forge_http, fake)
      on_exit(fn -> Application.delete_env(:vf_repo, :forge_http) end)

      assert {:ok, {GitHub, faked}} = GitHub.open(@repo, :api, @token, token_env: @var)
      assert faked.http == fake
    end
  end

  describe "the owner and name of a remote" do
    test "a registry opens the repository of each remote form, with its owner and name" do
      registry = Registry.register(Registry.with_defaults(), GitHub)

      for url <- [
            "git@github.com:octo/vf.git",
            "https://github.com/octo/vf",
            "https://github.com/octo/vf/",
            "ssh://git@github.com/octo/vf.git"
          ] do
        assert {:ok, {GitHub, state}} =
                 Registry.open(registry, url, :api, @token, token_env: @var)

        assert GitHub.repo(state) == %ForgeRepo{
                 host: "github.com",
                 port: nil,
                 owner: "octo",
                 name: "vf"
               }
      end
    end

    test "a remote with more path segments than an owner and a name is refused at open" do
      registry = Registry.register(Registry.with_defaults(), GitHub)

      assert {:error, {:usage, _message}} =
               Registry.open(registry, "https://github.com/octo/team/vf", :api, @token,
                 token_env: @var
               )
    end
  end

  describe "release_exists/2" do
    test "a 200 is true, and the tag is a path segment of the release-by-tag endpoint" do
      state = state([{:ok, 200, ~s({"id": 7})}])

      assert GitHub.release_exists(state, "release/1.0") == {:ok, true}
      assert_received {:http, :get, url, opts}
      assert url == @api <> "/releases/tags/release%2F1.0"
      assert opts[:token] == @token
      assert opts[:token_env] == @var
    end

    test "a 404 is false" do
      assert GitHub.release_exists(state([{:ok, 404, "Not Found"}]), "v1") == {:ok, false}
    end

    test "a refused token, a transport failure and another status are errors" do
      assert GitHub.release_exists(
               state([{:error, {:auth, "the forge refused the token"}}]),
               "v1"
             ) ==
               {:error, {:auth, "the forge refused the token"}}

      assert GitHub.release_exists(state([{:error, {:transport, "the request timed out"}}]), "v1") ==
               {:error, {:transport, "the request timed out"}}

      assert GitHub.release_exists(state([{:ok, 503, "busy"}]), "v1") ==
               {:error, {:transport, "the forge answered 503"}}
    end
  end

  describe "release_by_tag/2" do
    test "a 200 is the release reference, with the id and the tag" do
      assert GitHub.release_by_tag(state([{:ok, 200, ~s({"id": 7, "tag_name": "v1"})}]), "v1") ==
               {:ok, %{id: 7, tag: "v1"}}
    end

    test "a 404 is a usage error, because the publish recipe creates the release" do
      assert GitHub.release_by_tag(state([{:ok, 404, "Not Found"}]), "v1") ==
               {:error, {:usage, "no release for v1"}}
    end

    test "a reply that is not a release is a transport error" do
      for reply <- [
            {:ok, 200, "not json"},
            {:ok, 200, "[1, 2]"},
            {:ok, 200, ~s({"tag_name": "v1"})}
          ] do
        assert GitHub.release_by_tag(state([reply]), "v1") ==
                 {:error, {:transport, "the forge sent a reply that vf does not read"}}
      end
    end

    test "a failure of the call is passed through" do
      assert GitHub.release_by_tag(
               state([{:error, {:auth, "the forge refused the token"}}]),
               "v1"
             ) ==
               {:error, {:auth, "the forge refused the token"}}

      assert GitHub.release_by_tag(state([{:ok, 500, "boom"}]), "v1") ==
               {:error, {:transport, "the forge answered 500"}}
    end
  end

  describe "create_release/3" do
    test "POST creates the release with the tag and the notes, and returns its reference" do
      state = state([{:ok, 201, ~s({"id": 9, "tag_name": "v2"})}])

      assert GitHub.create_release(state, "v2", "notes") == {:ok, %{id: 9, tag: "v2"}}
      assert_received {:http, :post, url, opts}
      assert url == @api <> "/releases"
      assert JSON.decode!(opts[:body]) == %{"tag_name" => "v2", "name" => "v2", "body" => "notes"}
    end

    test "a 422 is a usage error that says the release may exist, and no request is retried" do
      assert {:error, {:usage, message}} =
               GitHub.create_release(state([{:ok, 422, "exists"}]), "v2", "n")

      assert message == "the forge refused a release for v2: it may already exist"
    end

    test "a reply that is not a release is a transport error, and other statuses are too" do
      assert GitHub.create_release(state([{:ok, 201, "[]"}]), "v2", "n") ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}

      assert GitHub.create_release(state([{:ok, 500, "boom"}]), "v2", "n") ==
               {:error, {:transport, "the forge answered 500"}}

      assert GitHub.create_release(
               state([{:error, {:transport, "the request could not be made"}}]),
               "v2",
               "n"
             ) ==
               {:error, {:transport, "the request could not be made"}}
    end
  end

  describe "upload_asset/4" do
    test "a same-name asset is deleted, and the bytes are uploaded to the uploads host" do
      state =
        state([
          {:ok, 200, ~s([{"id": 11, "name": "dist.tar"}, {"id": 12, "name": "other.txt"}])},
          {:ok, 204, ""},
          {:ok, 201, ~s({"id": 13})}
        ])

      assert GitHub.upload_asset(state, %{id: 7, tag: "v1"}, "dist.tar", ["ab", "cd"]) ==
               {:ok, :ok}

      assert_received {:http, :get, list_url, _}
      assert list_url == @api <> "/releases/7/assets?per_page=100"
      assert_received {:http, :delete, delete_url, _}
      assert delete_url == @api <> "/releases/assets/11"
      assert_received {:http, :post, upload_url, upload_opts}
      assert upload_url == @uploads <> "/releases/7/assets?name=dist.tar"
      assert upload_opts[:body] == "abcd"
      assert upload_opts[:content_type] == "application/octet-stream"
      refute_received {:http, :delete, _, _}
    end

    test "a name with characters outside the unreserved set is percent-encoded" do
      state = state([{:ok, 200, "[]"}, {:ok, 201, "{}"}])

      assert GitHub.upload_asset(state, %{id: 7, tag: "v1"}, "café 1.tar", ["x"]) == {:ok, :ok}
      assert_received {:http, :get, _, _}
      assert_received {:http, :post, url, _}
      assert url == @uploads <> "/releases/7/assets?name=caf%C3%A9%201.tar"
    end

    test "every asset of the name is deleted, and no request is sent when none has it" do
      state =
        state([
          {:ok, 200, ~s([{"id": 1, "name": "a"}, {"id": 2, "name": "a"}])},
          {:ok, 204, ""},
          {:ok, 204, ""},
          {:ok, 201, "{}"}
        ])

      assert GitHub.upload_asset(state, %{id: 7, tag: "v1"}, "a", ["x"]) == {:ok, :ok}
      assert_received {:http, :get, _, _}
      assert_received {:http, :delete, url_one, _}
      assert_received {:http, :delete, url_two, _}
      assert url_one == @api <> "/releases/assets/1"
      assert url_two == @api <> "/releases/assets/2"
    end

    test "a failed delete stops the upload, and its failure is returned" do
      state = state([{:ok, 200, ~s([{"id": 1, "name": "a"}])}, {:ok, 500, "boom"}])

      assert GitHub.upload_asset(state, %{id: 7, tag: "v1"}, "a", ["x"]) ==
               {:error, {:transport, "the forge answered 500"}}

      refute_received {:http, :post, _, _}
    end

    test "a failed delete that is a call error is returned" do
      state =
        state([
          {:ok, 200, ~s([{"id": 1, "name": "a"}])},
          {:error, {:transport, "the request timed out"}}
        ])

      assert GitHub.upload_asset(state, %{id: 7, tag: "v1"}, "a", ["x"]) ==
               {:error, {:transport, "the request timed out"}}
    end

    test "a failed list of the assets stops the upload" do
      assert GitHub.upload_asset(state([{:ok, 404, "Not Found"}]), %{id: 7, tag: "v1"}, "a", ["x"]) ==
               {:error, {:transport, "the forge answered 404"}}

      assert GitHub.upload_asset(
               state([{:error, {:auth, "the forge refused the token"}}]),
               %{id: 7, tag: "v1"},
               "a",
               ["x"]
             ) ==
               {:error, {:auth, "the forge refused the token"}}

      assert GitHub.upload_asset(
               state([{:ok, 200, ~s({"not": "a list"})}]),
               %{id: 7, tag: "v1"},
               "a",
               ["x"]
             ) ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}
    end

    test "a refused upload is an error, and so is a failed call of it" do
      assert GitHub.upload_asset(
               state([{:ok, 200, "[]"}, {:ok, 422, "exists"}]),
               %{id: 7, tag: "v1"},
               "a",
               ["x"]
             ) ==
               {:error, {:transport, "the forge answered 422"}}

      assert GitHub.upload_asset(
               state([{:ok, 200, "[]"}, {:error, {:transport, "the request timed out"}}]),
               %{id: 7, tag: "v1"},
               "a",
               ["x"]
             ) ==
               {:error, {:transport, "the request timed out"}}
    end
  end

  describe "create_pr/4" do
    test "POST opens the request from source into target, and returns its reference" do
      state = state([{:ok, 201, ~s({"number": 5, "state": "open"})}])

      assert GitHub.create_pr(state, "feature/x", "dev", "vf integrate feature/x") ==
               {:ok, %{id: 5, source: "feature/x", target: "dev"}}

      assert_received {:http, :post, url, opts}
      assert url == @api <> "/pulls"

      assert JSON.decode!(opts[:body]) == %{
               "title" => "vf integrate feature/x",
               "head" => "feature/x",
               "base" => "dev"
             }
    end

    test "a 201 that is not a pull request is a transport error" do
      for reply <- ["not json", "[]", ~s({"state": "open"})] do
        assert GitHub.create_pr(state([{:ok, 201, reply}]), "f", "dev", "t") ==
                 {:error, {:transport, "the forge sent a reply that vf does not read"}}
      end
    end

    test "a 422 returns the request that is already open for the branch" do
      state =
        state([
          {:ok, 422, "A pull request already exists"},
          {:ok, 200, ~s([{"number": 9}])}
        ])

      assert GitHub.create_pr(state, "feature/x", "dev", "t") ==
               {:ok, %{id: 9, source: "feature/x", target: "dev"}}

      assert_received {:http, :post, _, _}
      assert_received {:http, :get, url, _}

      assert url ==
               @api <>
                 "/pulls?" <>
                 URI.encode_query(%{state: "open", head: "octo:feature/x", base: "dev"})
    end

    test "a 422 with no open request, or with a reply that is not one, is an error" do
      assert {:error, {:usage, message}} =
               GitHub.create_pr(
                 state([{:ok, 422, "x"}, {:ok, 200, "[]"}]),
                 "feature/x",
                 "dev",
                 "t"
               )

      assert message == "the forge refused the review request from feature/x into dev"

      assert GitHub.create_pr(
               state([{:ok, 422, "x"}, {:ok, 200, ~s([{"id": 1}])}]),
               "f",
               "dev",
               "t"
             ) ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}

      assert GitHub.create_pr(state([{:ok, 422, "x"}, {:ok, 200, ~s({"x": 1})}]), "f", "dev", "t") ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}

      assert GitHub.create_pr(state([{:ok, 422, "x"}, {:ok, 500, "x"}]), "f", "dev", "t") ==
               {:error, {:transport, "the forge answered 500"}}

      assert GitHub.create_pr(
               state([{:ok, 422, "x"}, {:error, {:transport, "t"}}]),
               "f",
               "dev",
               "t"
             ) ==
               {:error, {:transport, "t"}}
    end

    test "another status and a failed call are errors" do
      assert GitHub.create_pr(state([{:ok, 500, "x"}]), "f", "dev", "t") ==
               {:error, {:transport, "the forge answered 500"}}

      assert GitHub.create_pr(state([{:error, {:transport, "t"}}]), "f", "dev", "t") ==
               {:error, {:transport, "t"}}
    end
  end

  describe "pr_state/2" do
    test "a closed request is closed, and the reviews are not asked for" do
      state = state([pull_reply("closed")])

      assert GitHub.pr_state(state, %{id: 5}) == {:ok, :closed}
      assert_received {:http, :get, url, _}
      assert url == @api <> "/pulls/5"
      refute_received {:http, :get, _, _}
    end

    test "an open request with no decision is open" do
      assert GitHub.pr_state(state([pull_reply("open"), reviews([])]), %{id: 5}) == {:ok, :open}

      assert GitHub.pr_state(state([pull_reply("open"), reviews([{"bob", "COMMENTED"}])]), %{
               id: 5
             }) == {:ok, :open}
    end

    test "an approval is approved, and the latest decision of each reviewer counts" do
      assert GitHub.pr_state(state([pull_reply("open"), reviews([{"alice", "APPROVED"}])]), %{
               id: 5
             }) ==
               {:ok, :approved}

      assert GitHub.pr_state(
               state([
                 pull_reply("open"),
                 reviews([{"alice", "APPROVED"}, {"alice", "CHANGES_REQUESTED"}])
               ]),
               %{id: 5}
             ) == {:ok, :changes_requested}

      assert GitHub.pr_state(
               state([
                 pull_reply("open"),
                 reviews([{"alice", "CHANGES_REQUESTED"}, {"alice", "COMMENTED"}])
               ]),
               %{id: 5}
             ) == {:ok, :changes_requested}

      assert GitHub.pr_state(
               state([pull_reply("open"), reviews([{"bob", "APPROVED"}, {"bob", "DISMISSED"}])]),
               %{id: 5}
             ) == {:ok, :open}
    end

    test "a request that changes is changes_requested, whoever approved it" do
      assert GitHub.pr_state(
               state([
                 pull_reply("open"),
                 reviews([{"alice", "APPROVED"}, {"bob", "CHANGES_REQUESTED"}])
               ]),
               %{id: 5}
             ) == {:ok, :changes_requested}
    end

    test "a missing request is a usage error" do
      assert GitHub.pr_state(state([{:ok, 404, "Not Found"}]), %{id: 5}) ==
               {:error, {:usage, "no review request 5"}}
    end

    test "a reply that is not a request, or a list of reviews that is not one, is a transport error" do
      assert GitHub.pr_state(state([{:ok, 200, "not json"}]), %{id: 5}) ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}

      assert GitHub.pr_state(state([pull_reply("open"), {:ok, 200, ~s({"x": 1})}]), %{id: 5}) ==
               {:error, {:transport, "the forge sent a reply that vf does not read"}}
    end

    test "other statuses and failed calls are errors" do
      assert GitHub.pr_state(state([{:ok, 500, "x"}]), %{id: 5}) ==
               {:error, {:transport, "the forge answered 500"}}

      assert GitHub.pr_state(state([{:error, {:transport, "t"}}]), %{id: 5}) ==
               {:error, {:transport, "t"}}

      assert GitHub.pr_state(state([pull_reply("open"), {:ok, 500, "x"}]), %{id: 5}) ==
               {:error, {:transport, "the forge answered 500"}}

      assert GitHub.pr_state(state([pull_reply("open"), {:error, {:transport, "t"}}]), %{id: 5}) ==
               {:error, {:transport, "t"}}
    end
  end

  describe "the callbacks with no call" do
    test "protected branches are unsupported, and the capabilities are the releases and the assets" do
      assert {:error, {:unsupported, _message}} = GitHub.protected_branches(:state)

      assert GitHub.capabilities(:state) ==
               %Capabilities{releases: true, assets: true, protected_branches: false}

      assert GitHub.notes_fetch_refspec(:state) == "+refs/notes/vibeflow:refs/notes/vibeflow"
      assert GitHub.repo(open_state()) == @repo
    end
  end

  describe "auth_probe/2" do
    test "a 200 from GET /user is ok, and the probe sends the token it is given" do
      assert GitHub.auth_probe(state([{:ok, 200, "{}"}]), "other-token") == :ok
      assert_received {:http, :get, "https://api.github.com/user", opts}
      assert opts[:token] == "other-token"
    end

    test "a refused token is an auth error, and another status is a transport error" do
      assert GitHub.auth_probe(state([{:error, {:auth, "the forge refused the token"}}]), @token) ==
               {:error, {:auth, "the forge refused the token"}}

      assert GitHub.auth_probe(state([{:ok, 500, "x"}]), @token) ==
               {:error, {:transport, "the forge answered 500"}}
    end
  end

  describe "the token never reaches an error message (F-I3, AD-9)" do
    test "every failure path of the adapter leaves the token out of its message" do
      failures = [
        [{:error, {:auth, "the forge refused the token"}}],
        [{:error, {:transport, "the request timed out"}}],
        [{:ok, 404, "x"}],
        [{:ok, 422, "x"}],
        [{:ok, 500, "x"}],
        [{:ok, 200, "not json"}],
        [{:ok, 200, "[]"}, {:error, {:transport, "t"}}],
        [{:ok, 200, ~s([{"id": 1, "name": "a"}])}, {:ok, 500, "x"}],
        [{:ok, 422, "x"}, {:ok, 200, "[]"}],
        [{:ok, 200, JSON.encode!(%{"number" => 5, "state" => "open"})}, {:ok, 500, "x"}]
      ]

      for script <- failures do
        for call <- [
              fn s -> GitHub.release_by_tag(s, "v1") end,
              fn s -> GitHub.create_release(s, "v1", "n") end,
              fn s -> GitHub.upload_asset(s, %{id: 7, tag: "v1"}, "a", ["x"]) end,
              fn s -> GitHub.create_pr(s, "f", "dev", "t") end,
              fn s -> GitHub.pr_state(s, %{id: 5}) end,
              fn s -> GitHub.auth_probe(s, "x") end
            ] do
          case call.(state(script)) do
            {:error, {_kind, message}} -> refute message =~ @token, inspect(script)
            _ok -> :ok
          end
        end
      end
    end
  end
end
