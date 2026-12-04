defmodule Vf.Release.PublishTest do
  # async: false, because the fake GitHub is the HTTP layer of the VM and the token is in the environment.
  use ExUnit.Case, async: false

  alias Vf.Config.Policy
  alias Vf.Git.Backend
  alias Vf.Git.Wrapper
  alias Vf.Pipeline.{Cx, Repo}
  alias Vf.Release.Publish
  alias Vf.TestMock.FakeGitHub, as: Fake
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  @token "tok-SECRET-publish"
  @var "VF_FORGE_TOKEN"
  @forge %{"release.type" => {:str, "forge"}, "forge.transport.publish" => {:str, "api"}}

  setup do
    scratch = Tmp.dir("vf_release_publish_")
    on_exit(fn -> File.rm_rf!(scratch) end)

    root = TestRepo.copy(Path.join(scratch, "repo"))

    :ok =
      Wrapper.config_set(
        Backend.handle(root, %{}),
        "remote.origin.url",
        "git@github.com:octo/vf.git"
      )

    dist = Path.join(root, "dist")
    File.mkdir_p!(Path.join(dist, "nested"))
    File.write!(Path.join(dist, "a.tar"), "A-bytes")
    File.write!(Path.join(dist, "b.tar"), "B-bytes")

    fake = Fake.start()
    Fake.install(fake)
    System.put_env(@var, @token)

    on_exit(fn ->
      Fake.uninstall()
      Fake.stop(fake)
      System.delete_env(@var)
      System.delete_env("VF_TEST_OTHER_TOKEN")
    end)

    %{root: root, fake: fake}
  end

  defp cx(root, argv, values \\ @forge) do
    %Cx{
      event_id: "event-1",
      repo: %Repo{root: root, handle: Backend.handle(root, %{}), backend: Wrapper},
      policy: %Policy{values: values, sources: %{}},
      actor: nil,
      env: %{},
      cwd: root,
      argv: argv
    }
  end

  defp publish(root, argv \\ ["publish", "v1"], values \\ @forge) do
    with {:ok, cx} <- Publish.preflight(cx(root, argv, values)), do: Publish.act(cx)
  end

  defp output({:ok, _outcome, cx}), do: IO.iodata_to_binary(cx.output)

  # The POST requests that create a release. Publish never creates one: the publish recipe does.
  defp release_creates(fake) do
    for {"POST", url} <- Fake.requests(fake), URI.parse(url).path =~ ~r{/releases$}, do: url
  end

  test "the action is named publish, needs the repository, and mutates as publish" do
    assert Publish.name() == "publish"
    assert Publish.needs() == :repo
    assert Publish.mutation() == :publish
  end

  describe "preflight" do
    test "the argument is one tag", %{root: root} do
      for argv <- [["publish"], ["publish", "a", "b"], ["publish", "-x"], ["publish", ""]] do
        assert Publish.preflight(cx(root, argv)) ==
                 {:error, {:usage, "publish takes one tag: vf publish TAG"}},
               inspect(argv)
      end
    end

    test "the repository must have release.type forge", %{root: root} do
      refused =
        {:error, {:refused, "release.type is not forge: there is no forge release to publish to"}}

      assert Publish.preflight(
               cx(root, ["publish", "v1"], %{"forge.transport.publish" => {:str, "api"}})
             ) ==
               refused

      assert Publish.preflight(
               cx(root, ["publish", "v1"], Map.put(@forge, "release.type", {:str, "npm"}))
             ) ==
               refused
    end

    test "the cli transport, which is the default, is not available", %{root: root} do
      assert Publish.preflight(cx(root, ["publish", "v1"], %{"release.type" => {:str, "forge"}})) ==
               {:error, {:not_available, "the cli transport is not built in this build"}}
    end

    test "the wrapper transport refuses, and the message names the command key", %{root: root} do
      values = %{"release.type" => {:str, "forge"}, "forge.transport" => {:str, "wrapper"}}

      assert {:error, {:not_available, message}} =
               Publish.preflight(cx(root, ["publish", "v1"], values))

      assert message =~ "forge.transport.publish"
    end

    test "a repository with no origin remote is refused, and the message names it", %{root: root} do
      {:ok, _out} =
        Wrapper.run(Backend.handle(root, %{}), ["config", "--unset", "remote.origin.url"])

      assert Publish.preflight(cx(root, ["publish", "v1"])) ==
               {:error, {:usage, "no remote named origin is configured"}}
    end

    test "a missing token is refused, and the message names the variable", %{root: root} do
      System.delete_env(@var)

      assert Publish.preflight(cx(root, ["publish", "v1"])) ==
               {:error, {:auth, "no forge token: set VF_FORGE_TOKEN"}}
    end

    test "a flavour with no adapter is unsupported", %{root: root} do
      values = Map.put(@forge, "forge.flavour", {:str, "gitlab"})

      assert Publish.preflight(cx(root, ["publish", "v1"], values)) ==
               {:error, {:unsupported, "no adapter is registered for gitlab"}}
    end

    test "the flavour and the token variable the policy names are used", %{root: root} do
      System.delete_env(@var)
      System.put_env("VF_TEST_OTHER_TOKEN", @token)

      values =
        Map.merge(@forge, %{
          "forge.flavour" => {:str, "github"},
          "forge.token_env" => {:str, "VF_TEST_OTHER_TOKEN"}
        })

      assert {:ok, %Cx{}} = Publish.preflight(cx(root, ["publish", "v1"], values))
    end
  end

  describe "act" do
    test "the files of dist/ are uploaded to the release of the tag, and the output names them",
         %{root: root, fake: fake} do
      Fake.put_release(fake, "v1")

      assert {:ok, :pass, _cx} = result = publish(root)
      assert output(result) == "published 2 file(s) to v1: a.tar, b.tar\n"
      assert Fake.assets(fake, "v1") == ["a.tar", "b.tar"]
      assert Fake.asset(fake, "v1", "a.tar") == "A-bytes"
      assert Fake.asset(fake, "v1", "b.tar") == "B-bytes"
    end

    test "an existing release is reused, and publish creates no release", %{root: root, fake: fake} do
      Fake.put_release(fake, "v1")

      assert {:ok, :pass, _cx} = publish(root)
      assert release_creates(fake) == []
      assert Fake.assets(fake, "v1") == ["a.tar", "b.tar"]
    end

    test "a second publish replaces each asset of the same name", %{root: root, fake: fake} do
      Fake.put_release(fake, "v1")
      assert {:ok, :pass, _cx} = publish(root)

      File.write!(Path.join([root, "dist", "a.tar"]), "A-new")
      assert {:ok, :pass, _cx} = publish(root)

      assert Fake.assets(fake, "v1") == ["a.tar", "b.tar"]
      assert Fake.asset(fake, "v1", "a.tar") == "A-new"
    end

    test "a file name outside the unreserved characters is uploaded under its own name", %{
      root: root,
      fake: fake
    } do
      Fake.put_release(fake, "v1")
      File.write!(Path.join([root, "dist", "café.tar"]), "C")

      assert {:ok, :pass, _cx} = publish(root)
      assert Fake.asset(fake, "v1", "café.tar") == "C"
    end

    test "a tag with no release is created with the notes vf release TAG, and the files go to it",
         %{root: root, fake: fake} do
      test_pid = self()

      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :post and String.ends_with?(url, "/releases"),
          do: send(test_pid, {:create, Keyword.get(opts, :body)})

        Fake.handle(fake, method, url, opts)
      end)

      assert {:ok, :pass, cx} = publish(root, ["publish", "v9"])
      assert IO.iodata_to_binary(cx.output) == "published 2 file(s) to v9: a.tar, b.tar\n"
      assert_received {:create, body}
      assert JSON.decode!(body) == %{"tag_name" => "v9", "name" => "v9", "body" => "vf release v9"}
      assert length(release_creates(fake)) == 1
      assert Fake.assets(fake, "v9") == ["a.tar", "b.tar"]
    end

    test "a create the forge refuses is publish-failed, and nothing is uploaded",
         %{root: root, fake: fake} do
      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :post and String.ends_with?(url, "/releases"),
          do: {:ok, 422, "Validation Failed"},
          else: Fake.handle(fake, method, url, opts)
      end)

      assert {:ok, {:error, :publish_failed}, cx} = publish(root, ["publish", "v9"])

      assert IO.iodata_to_binary(cx.output) ==
               "vf publish: publish-failed: release v9: the forge refused a release for v9: it may already exist\n"

      assert Fake.assets(fake, "v9") == []
    end

    test "another failure to read the release is returned as it is", %{root: root, fake: fake} do
      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :get and String.contains?(url, "/releases/tags/"),
          do: {:ok, 500, "busy"},
          else: Fake.handle(fake, method, url, opts)
      end)

      assert publish(root) == {:error, {:transport, "the forge answered 500"}}
    end

    test "a dist/ with no file, or with no dist/ at all, is refused", %{root: root, fake: fake} do
      Fake.put_release(fake, "v1")
      File.rm!(Path.join([root, "dist", "a.tar"]))
      File.rm!(Path.join([root, "dist", "b.tar"]))

      assert publish(root) == {:error, {:refused, "dist/ has no files to upload"}}

      File.rm_rf!(Path.join(root, "dist"))
      assert publish(root) == {:error, {:refused, "dist/ has no files to upload"}}

      # A tag with no release is refused the same way, and no create is sent.
      assert publish(root, ["publish", "v9"]) == {:error, {:refused, "dist/ has no files to upload"}}

      assert Fake.requests(fake) == []
    end

    test "a failed upload is publish-failed: exit 1, the forge's message, and the uploads before it stay",
         %{root: root, fake: fake} do
      Fake.put_release(fake, "v1")

      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :post and String.contains?(url, "name=b.tar"),
          do: {:ok, 503, "busy"},
          else: Fake.handle(fake, method, url, opts)
      end)

      assert {:ok, {:error, :publish_failed}, cx} = publish(root)

      assert IO.iodata_to_binary(cx.output) ==
               "vf publish: publish-failed: b.tar: the forge answered 503\n"

      assert Fake.assets(fake, "v1") == ["a.tar"]
      refute IO.iodata_to_binary(cx.output) =~ @token
    end
  end
end
