defmodule Vf.CLI.Doctor.ForgeTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.{Doctor, FakeForge}
  alias Vf.Forge.Registry

  @token "tok-SECRET-value"

  defp registry, do: Registry.register(Registry.with_defaults(), FakeForge)

  # A GitHub repository, with its policy under forge.transport and forge.token_env as given.
  defp forge_repo(policy \\ %{}, origin \\ "git@github.com:o/n.git") do
    root = repo(origin)
    set_config!(root, "vf.namespace", "acme")
    %{root: root, policy: %{"acme" => policy}}
  end

  defp run(%{root: root, policy: user}, env_extra, opts) do
    env = Map.merge(env(bin(%{"git" => :git, "fakeforge" => "fakeforge 1.2.0"}), user), env_extra)
    Doctor.run(root, env, Keyword.merge([registry: registry()], opts))
  end

  describe "a remote that is not a forge" do
    test "a host that no flavour names has no forge lines" do
      assert {0, report} =
               Doctor.run(repo("https://forge.example.org/o/n"), env(bin(%{"git" => :git})))

      refute report =~ "forge"
    end

    test "a remote that does not parse has no forge lines" do
      assert {0, report} =
               Doctor.run(repo("https://github.com/onlyone"), env(bin(%{"git" => :git})))

      refute report =~ "forge"
    end

    test "no origin remote has no forge lines" do
      assert {0, report} = Doctor.run(repo(), env(bin(%{"git" => :git})))
      refute report =~ "forge"
    end

    test "a flavour named by the policy is the hint, even for an unknown host" do
      root = repo("https://forge.example.org/o/n")
      env = env(bin(%{"git" => :git}), %{"acme" => %{"forge" => %{"flavour" => "gitea"}}})
      set_config!(root, "vf.namespace", "acme")

      assert {0, report} = Doctor.run(root, env)
      assert report =~ "WARN forge forge.example.org: no gitea adapter is registered; not checked"
    end
  end

  test "no adapter registered for the flavour is a WARN" do
    ctx = forge_repo()

    assert {0, report} =
             Doctor.run(ctx.root, env(bin(%{"git" => :git}), ctx.policy),
               registry: Registry.with_defaults()
             )

    assert report =~ "WARN forge github.com: no github adapter is registered; not checked"
  end

  test "a stub adapter is a WARN and nothing else is checked for it" do
    ctx = forge_repo(%{}, "git@gitlab.com:o/n.git")
    stubbed = Registry.register(Registry.with_defaults(), Vf.Forge.GitLab)

    assert {0, report} =
             Doctor.run(ctx.root, env(bin(%{"git" => :git}), ctx.policy), registry: stubbed)

    assert report =~
             "WARN forge gitlab.com: the gitlab adapter is not built in this build; not checked"

    refute report =~ "token"
  end

  test "an adapter that cannot open the repository is a FAIL" do
    ctx = forge_repo(%{}, "git@github.com:broken/n.git")

    assert {1, report} =
             Doctor.run(ctx.root, env(bin(%{"git" => :git}), ctx.policy), registry: registry())

    assert report =~ "FAIL forge github.com: cannot open"
  end

  describe "transport api (§5.5 step 5)" do
    setup do
      %{ctx: forge_repo(%{"forge" => %{"transport" => "api"}})}
    end

    test "with no token, the variable named by forge.token_env is a FAIL", %{ctx: ctx} do
      assert {1, report} = run(ctx, %{}, [])

      assert report =~
               "FAIL VF_FORGE_TOKEN is not set; the api transport for github.com needs a token"
    end

    test "an empty token is not set", %{ctx: ctx} do
      assert {1, report} = run(ctx, %{"VF_FORGE_TOKEN" => ""}, [])
      assert report =~ "FAIL VF_FORGE_TOKEN is not set"
    end

    test "with a token, the variable is set and the auth probe runs", %{ctx: ctx} do
      assert {0, report} = run(ctx, %{"VF_FORGE_TOKEN" => "ok"}, [])
      assert report =~ "PASS VF_FORGE_TOKEN is set for github.com"
      assert report =~ "PASS forge github.com accepts the token (auth probe)"
    end

    test "a refused token is a FAIL that carries the adapter's refusal, and never the token", %{
      ctx: ctx
    } do
      assert {1, report} = run(ctx, %{"VF_FORGE_TOKEN" => "bad"}, [])
      assert report =~ "FAIL forge github.com: refused"
      refute report =~ "bad"
    end

    test "a transport failure of the probe is a FAIL with the adapter's message", %{ctx: ctx} do
      assert {1, report} = run(ctx, %{"VF_FORGE_TOKEN" => "boom"}, [])
      assert report =~ "FAIL forge github.com probe failed: the request timed out"
    end

    test "a probe that is not built is a WARN", %{ctx: ctx} do
      assert {0, report} = run(ctx, %{"VF_FORGE_TOKEN" => "stub"}, [])
      assert report =~ "WARN forge github.com: the auth probe is not built in this build"
    end

    test "with no token, no probe is made", %{ctx: ctx} do
      assert {1, report} = run(ctx, %{}, [])
      refute report =~ "auth probe"
    end

    test "the token value is never printed, in any line", %{ctx: ctx} do
      assert {_code, report} = run(ctx, %{"VF_FORGE_TOKEN" => @token}, [])
      refute report =~ @token
    end
  end

  describe "a custom token variable" do
    test "forge.token_env names the variable that is checked" do
      ctx = forge_repo(%{"forge" => %{"transport" => "api", "token_env" => "MY_FORGE_TOKEN"}})

      assert {1, report} = run(ctx, %{}, [])
      assert report =~ "FAIL MY_FORGE_TOKEN is not set"
    end
  end

  describe "transport cli (§5.5 step 4)" do
    test "a forge CLI that is not on PATH is a WARN" do
      ctx = forge_repo(%{"forge" => %{"transport" => "cli"}})
      env = env(bin(%{"git" => :git}), ctx.policy)

      assert {0, report} = Doctor.run(ctx.root, env, registry: registry())

      assert report =~
               "WARN forge github.com: fakeforge is not on PATH; install fakeforge 1.2.0 or later"
    end

    test "a forge CLI older than its minimum is a WARN" do
      ctx = forge_repo(%{"forge" => %{"transport" => "cli"}})
      env = env(bin(%{"git" => :git, "fakeforge" => "fakeforge 1.0.0"}), ctx.policy)

      assert {0, report} = Doctor.run(ctx.root, env, registry: registry())
      assert report =~ "WARN forge github.com: fakeforge 1.0.0 is older than the minimum 1.2.0"
    end

    test "a current forge CLI passes, and no token line is printed" do
      ctx = forge_repo(%{"forge" => %{"transport" => "cli"}})
      env = env(bin(%{"git" => :git, "fakeforge" => "fakeforge 1.2.0"}), ctx.policy)

      assert {0, report} = Doctor.run(ctx.root, env, registry: registry())
      assert report =~ "PASS forge github.com: fakeforge 1.2.0 (minimum 1.2.0)"
      refute report =~ "VF_FORGE_TOKEN"
    end

    test "a token is probed through the api adapter, whatever the transport" do
      ctx = forge_repo(%{"forge" => %{"transport" => "cli"}})

      assert {0, report} = run(ctx, %{"VF_FORGE_TOKEN" => "ok"}, [])
      assert report =~ "PASS forge github.com: fakeforge 1.2.0 (minimum 1.2.0)"
      assert report =~ "PASS forge github.com accepts the token (auth probe)"
      refute report =~ "VF_FORGE_TOKEN"
    end
  end

  test "transport wrapper runs no transport checks" do
    ctx = forge_repo(%{"forge" => %{"transport" => "wrapper"}})
    env = env(bin(%{"git" => :git}), ctx.policy)

    assert {0, report} = Doctor.run(ctx.root, env, registry: registry())
    refute report =~ "VF_FORGE_TOKEN"
    refute report =~ "fakeforge"
  end

  test "forge.transport.doctor overrides the global transport for this command" do
    ctx = forge_repo(%{"forge" => %{"transport" => "cli"}, "forge.transport.doctor" => "api"})

    assert {1, report} = run(ctx, %{}, [])
    assert report =~ "FAIL VF_FORGE_TOKEN is not set"
  end
end
