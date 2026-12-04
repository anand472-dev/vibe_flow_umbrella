defmodule Vf.MainForgeTest do
  # async: false, because capture_io(:stderr) swaps the standard error of the VM, and the fake GitHub
  # is the HTTP layer of the VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Git.Backend
  alias Vf.Git.Wrapper
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Main
  alias Vf.Schema.{Actor, UUID}
  alias Vf.TestMock.FakeGitHub, as: Fake
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  @token "tok-SECRET-route"
  @var "VF_FORGE_TOKEN"
  @remote "git@github.com:octo/vf.git"

  setup do
    scratch = Tmp.dir("vf_main_forge_")
    on_exit(fn -> File.rm_rf!(scratch) end)

    root = TestRepo.copy(Path.join(scratch, "repo"))
    handle = Backend.handle(root, %{})
    :ok = Wrapper.config_set(handle, "remote.origin.url", @remote)

    env = %{
      "VF_STATE_DIR" => Path.join(scratch, "state"),
      "XDG_CONFIG_HOME" => Path.join(scratch, "config"),
      @var => @token
    }

    fake = Fake.start()
    Fake.install(fake)
    System.put_env(@var, @token)

    on_exit(fn ->
      Fake.uninstall()
      Fake.stop(fake)
      System.delete_env(@var)
    end)

    %{root: root, env: env, fake: fake}
  end

  # Runs `vf` with argv in root, and returns the exit code with what it printed.
  defp run(argv, root, env) do
    parent = self()

    err =
      capture_io(:stderr, fn ->
        out = capture_io(fn -> send(parent, {:code, Main.run(argv, root, env)}) end)
        send(parent, {:out, out})
      end)

    assert_received {:code, code}
    assert_received {:out, out}
    %{code: code, out: out, err: err}
  end

  defp set_config(root, key, value), do: Wrapper.config_set(Backend.handle(root, %{}), key, value)

  # A repository that `vf init` has set up, with a topic branch checked out.
  defp flow!(root, env) do
    assert %{code: 0} = run(["init"], root, env)
    {:ok, _out} = Wrapper.run(Backend.handle(root, %{}), ["switch", "-c", "feature/x"])
    :ok
  end

  defp attest!(root, result) do
    handle = Backend.handle(root, %{})
    ledger = %Ledger{root: root, backend: Wrapper, env: %{}}
    {:ok, head} = Wrapper.ref_tip(handle, "refs/heads/feature/x")
    {:ok, tree} = Wrapper.run(handle, ["rev-parse", "#{head}^{tree}"])

    attestation = %Attestation{
      v: 1,
      commit: head,
      tree: String.trim(tree.stdout),
      actor: %Actor{kind: :unknown},
      gates: %GateResult{result: result},
      event_id: UUID.v7(),
      vf_version: "0.1.0"
    }

    {:ok, staged} = Ledger.stage_note(ledger, attestation)
    {:ok, tx} = Wrapper.ref_tx(handle)
    {:ok, tx} = Ledger.write_in_tx(ledger, tx, staged)
    :ok = Wrapper.ref_commit(tx, "vf test: attest")
  end

  describe "vf integrate" do
    test "opens the review request on the api transport, and waits for its approval",
         %{root: root, env: env, fake: fake} do
      flow!(root, env)
      attest!(root, :pass)

      assert %{code: 1, out: out} = run(["integrate"], root, env)
      assert out =~ "review request 1 for feature/x into dev is open"
      refute out =~ @token
      assert Fake.pull_state(fake, 1) == "open"

      Fake.put_review(fake, 1, "alice", "APPROVED")

      # The topic is checked out in the main worktree, which integrate cannot remove, so the approved
      # request is refused before any git call changes a ref or reaches the remote.
      assert %{code: 2, err: err} = run(["integrate"], root, env)
      assert err =~ "feature/x is checked out in the main worktree"
      refute err =~ @token
    end

    test "a commit the gate has not passed on is refused, and the forge is not asked", %{
      root: root,
      env: env,
      fake: fake
    } do
      flow!(root, env)

      assert %{code: 2, err: err} = run(["integrate"], root, env)
      assert err =~ "the quality gate has not passed on"
      assert Fake.requests(fake) == []
    end

    test "a repository that vf init has not set up is refused", %{root: root, env: env} do
      assert %{code: 2, err: err} = run(["integrate"], root, env)
      assert err == "vf integrate: the repository is not initialized: run init first\n"
    end

    test "an argument is a usage error", %{root: root, env: env} do
      assert %{code: 2, err: err} = run(["integrate", "dev"], root, env)
      assert err == "vf integrate: integrate takes no arguments\n"
    end
  end

  describe "vf publish" do
    defp dist!(root) do
      dist = Path.join(root, "dist")
      File.mkdir_p!(dist)
      File.write!(Path.join(dist, "a.tar"), "A")
      File.write!(Path.join(dist, "b.tar"), "B")
    end

    defp forge_release!(root), do: set_config(root, "vf.release.type", "forge")

    test "uploads the dist/ files to the release of the tag", %{root: root, env: env, fake: fake} do
      Fake.put_release(fake, "v1")
      dist!(root)
      forge_release!(root)

      assert %{code: 0, out: out} = run(["publish", "v1"], root, env)
      assert out == "published 2 file(s) to v1: a.tar, b.tar\n"
      assert Fake.assets(fake, "v1") == ["a.tar", "b.tar"]
    end

    test "a failed upload is publish-failed, with exit 1 and the forge's message", %{
      root: root,
      env: env,
      fake: fake
    } do
      Fake.put_release(fake, "v1")
      dist!(root)
      forge_release!(root)

      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :post,
          do: {:ok, 503, "busy"},
          else: Fake.handle(fake, method, url, opts)
      end)

      assert %{code: 1, out: out} = run(["publish", "v1"], root, env)
      assert out == "vf publish: publish-failed: a.tar: the forge answered 503\n"
      refute out =~ @token
    end

    test "a tag with no release is created, and the files are uploaded to it", %{
      root: root,
      env: env,
      fake: fake
    } do
      dist!(root)
      forge_release!(root)

      assert %{code: 0, out: out} = run(["publish", "v9"], root, env)
      assert out == "published 2 file(s) to v9: a.tar, b.tar\n"
      creates = for {"POST", url} <- Fake.requests(fake), String.ends_with?(url, "/releases"), do: url
      assert length(creates) == 1
      assert Fake.assets(fake, "v9") == ["a.tar", "b.tar"]
    end

    test "a create the forge refuses is publish-failed, with exit 1 and the forge's message", %{
      root: root,
      env: env,
      fake: fake
    } do
      dist!(root)
      forge_release!(root)

      Application.put_env(:vf_repo, :forge_http, fn method, url, opts ->
        if method == :post and String.ends_with?(url, "/releases"),
          do: {:ok, 422, "Validation Failed"},
          else: Fake.handle(fake, method, url, opts)
      end)

      assert %{code: 1, out: out} = run(["publish", "v9"], root, env)

      assert out ==
               "vf publish: publish-failed: release v9: the forge refused a release for v9: it may already exist\n"

      assert Fake.assets(fake, "v9") == []
    end

    test "a missing dist/ is refused with exit 2, and no release is created", %{
      root: root,
      env: env,
      fake: fake
    } do
      forge_release!(root)

      assert %{code: 2, err: err} = run(["publish", "v9"], root, env)
      assert err == "vf publish: dist/ has no files to upload\n"
      assert Fake.requests(fake) == []
    end

    test "a missing tag argument is a usage error", %{root: root, env: env} do
      forge_release!(root)

      assert %{code: 2, err: err} = run(["publish"], root, env)
      assert err == "vf publish: publish takes one tag: vf publish TAG\n"
    end

    test "a repository whose release.type is not forge is refused", %{
      root: root,
      env: env,
      fake: fake
    } do
      assert %{code: 2, err: err} = run(["publish", "v1"], root, env)

      assert err ==
               "vf publish: release.type is not forge: there is no forge release to publish to\n"

      assert Fake.requests(fake) == []
    end
  end

  describe "the forge transport of publish and integrate" do
    test "publish and integrate use the api transport with no policy key, under the wrapper default",
         %{root: root, env: env, fake: fake} do
      flow!(root, env)
      attest!(root, :pass)

      assert %{code: 1, out: out} = run(["integrate"], root, env)
      assert out =~ "review request 1 for feature/x into dev is open"
      assert Fake.pull_state(fake, 1) == "open"

      Fake.put_release(fake, "v1")
      dist!(root)
      forge_release!(root)

      assert %{code: 0, out: out} = run(["publish", "v1"], root, env)
      assert out == "published 2 file(s) to v1: a.tar, b.tar\n"
    end

    test "a forge.transport.publish or forge.transport.integrate setting is refused as an unknown key, with exit 2",
         %{root: root, env: env, fake: fake} do
      message = "unknown key: vf publish and vf integrate always use the api transport"

      set_config(root, "vf.forge.transport.publish", "api")

      assert %{code: 2, err: err} = run(["publish", "v1"], root, env)
      assert err == "vf publish: policy: {:invalid, \"forge.transport.publish\", \"#{message}\"}\n"

      {:ok, _out} =
        Wrapper.run(Backend.handle(root, %{}), ["config", "--unset", "vf.forge.transport.publish"])

      set_config(root, "vf.forge.transport.integrate", "api")

      assert %{code: 2, err: err} = run(["integrate"], root, env)
      assert err == "vf integrate: policy: {:invalid, \"forge.transport.integrate\", \"#{message}\"}\n"
      assert Fake.requests(fake) == []
    end
  end
end
