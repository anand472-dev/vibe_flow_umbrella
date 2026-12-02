defmodule Vf.Forge.ApiTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.{Api, TestServer}

  @token "tok-SECRET-value"

  defp opts(extra \\ []), do: Keyword.merge([token: @token, token_env: "VF_FORGE_TOKEN"], extra)

  test "a GET returns the status and body, and sends the token as a bearer header" do
    {base, agent} = TestServer.start([{200, ~s({"ok":true})}])

    assert Api.request(:get, base <> "/repos/o/n", opts()) == {:ok, 200, ~s({"ok":true})}
    assert [{"GET", "/repos/o/n", "Bearer " <> @token}] = TestServer.requests(agent)
  end

  test "a missing or empty token sends nothing and names the variable" do
    {base, agent} = TestServer.start([])

    for token <- [nil, ""] do
      assert {:error, {:auth, message}} = Api.request(:get, base, opts(token: token))
      assert message == "no forge token: set VF_FORGE_TOKEN"
    end

    assert TestServer.requests(agent) == []
  end

  test "401 and 403 are auth errors, and the token is absent from the message" do
    for status <- [401, 403] do
      {base, _agent} = TestServer.start([{status, "denied"}])

      assert {:error, {:auth, message}} = Api.request(:get, base, opts())
      assert message == "the forge refused the token"
      refute message =~ @token
    end
  end

  test "a 404 is returned for the adapter to map" do
    {base, _agent} = TestServer.start([{404, "no such release"}])

    assert Api.request(:get, base, opts()) == {:ok, 404, "no such release"}
  end

  test "a redirect is not followed, and is a transport error" do
    {base, agent} = TestServer.start([{302, "", [{"location", "http://example.invalid/"}]}])

    assert {:error, {:transport, message}} = Api.request(:get, base, opts())
    assert message =~ "redirects are not followed"
    assert length(TestServer.requests(agent)) == 1
  end

  test "a 5xx on an idempotent method is retried once, and a second success is returned" do
    {base, agent} = TestServer.start([{503, "busy"}, {200, "ok"}])

    assert Api.request(:get, base, opts()) == {:ok, 200, "ok"}
    assert length(TestServer.requests(agent)) == 2
  end

  test "PUT and DELETE are idempotent, so a 5xx is retried for them too" do
    for method <- [:put, :delete] do
      {base, agent} = TestServer.start([{502, "bad gateway"}, {204, ""}])

      assert Api.request(method, base, opts(body: "{}")) == {:ok, 204, ""}
      assert length(TestServer.requests(agent)) == 2
    end
  end

  test "a 5xx that persists after one retry is a transport error" do
    {base, agent} = TestServer.start([{503, "busy"}, {503, "busy"}])

    assert Api.request(:get, base, opts()) == {:error, {:transport, "the forge answered 503"}}
    assert length(TestServer.requests(agent)) == 2
  end

  test "POST is never retried" do
    {base, agent} = TestServer.start([{503, "busy"}, {201, "created"}])

    assert Api.request(:post, base, opts(body: ~s({"tag":"v1"}))) ==
             {:error, {:transport, "the forge answered 503"}}

    assert length(TestServer.requests(agent)) == 1
  end

  test "PATCH is sent with its body and is never retried" do
    {base, agent} = TestServer.start([{500, "x"}])

    assert {:error, {:transport, _}} = Api.request(:patch, base, opts(body: "{}", content_type: "application/merge-patch+json"))
    assert [{"PATCH", "/", _auth}] = TestServer.requests(agent)
  end

  test "a request that takes longer than the timeout is a transport error" do
    {base, _agent} = TestServer.start([{:delay, 1_000, {200, "late"}}])

    assert Api.request(:get, base, opts(timeout: 100)) == {:error, {:transport, "the request timed out"}}
  end

  test "a connection that cannot be made is a transport error" do
    {:ok, listen} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)

    assert Api.request(:get, "http://127.0.0.1:#{port}", opts()) ==
             {:error, {:transport, "the request could not be made"}}
  end

  test "TLS verifies the peer for https, and uses no TLS otherwise" do
    options = Api.ssl_options("https://forge.example.org/api")

    assert options[:verify] == :verify_peer
    assert is_list(options[:cacerts])
    assert Keyword.has_key?(options, :customize_hostname_check)
    assert Api.ssl_options("http://127.0.0.1:8080/") == []
  end

  test "no error message contains the token, whatever the failure" do
    for script <- [[{401, ""}], [{503, ""}, {503, ""}], [{302, ""}], [{:delay, 500, {200, ""}}]] do
      {base, _agent} = TestServer.start(script)
      result = Api.request(:get, base, opts(timeout: 100))

      assert {:error, {_tag, message}} = result
      refute message =~ @token
    end
  end
end
