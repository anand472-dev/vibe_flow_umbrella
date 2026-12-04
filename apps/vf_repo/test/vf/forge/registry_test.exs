defmodule Vf.Forge.RegistryTest do
  use ExUnit.Case, async: true

  alias Vf.Forge.{GitHub, Registry}

  @token "vf-registry-token"

  test "with_defaults is empty, and register keeps registration order without duplicates" do
    registry = Registry.with_defaults()

    assert registry.adapters == []

    registry =
      registry
      |> Registry.register(GitHub)
      |> Registry.register(Vf.Forge.GitLab)
      |> Registry.register(GitHub)

    assert registry.adapters == [GitHub, Vf.Forge.GitLab]
  end

  # FG-6: open/4 with no adapter for the flavour returns {:error, {:unsupported, _}} (F-I2).
  test "FG-6: a remote with no adapter for its flavour is unsupported" do
    assert {:error, {:unsupported, message}} =
             Registry.open(Registry.with_defaults(), "https://github.com/o/n", :api, @token)

    assert message == "no adapter is registered for github"
  end

  test "FG-6: an unknown host is unsupported, and the message names the host" do
    registry = Registry.register(Registry.with_defaults(), GitHub)

    assert {:error, {:unsupported, message}} =
             Registry.open(registry, "https://forge.example.org/o/n", :api, @token)

    assert message == "no adapter is registered for the host forge.example.org"
  end

  test "the registered stub for the flavour is asked to open, and it refuses as not available" do
    registry = Registry.register(Registry.with_defaults(), Vf.Forge.GitLab)

    assert Registry.open(registry, "git@gitlab.com:o/n.git", :api, @token) ==
             {:error, {:not_available, "the gitlab adapter is not built in this build"}}
  end

  test "the policy hint decides the flavour, and a hint with no adapter is unsupported" do
    registry = Registry.register(Registry.with_defaults(), GitHub) |> Registry.put_hint(:gitea)

    assert {:error, {:unsupported, "no adapter is registered for gitea"}} =
             Registry.open(registry, "https://github.com/o/n", :api, @token)
  end

  test "lookup returns the adapter for a flavour, or unsupported when none is registered" do
    registry = Registry.register(Registry.with_defaults(), GitHub)

    assert Registry.lookup(registry, :github) == {:ok, GitHub}

    assert Registry.lookup(registry, :gitea) ==
             {:error, {:unsupported, "no adapter is registered for gitea"}}

    assert {:error, {:unsupported, "no adapter is registered for the host h.example"}} =
             Registry.lookup(registry, {:unknown, "h.example"})
  end

  test "a remote that does not parse is a usage error from the registry" do
    registry = Registry.register(Registry.with_defaults(), GitHub)

    assert {:error, {:usage, _}} =
             Registry.open(registry, "https://github.com/onlyone", :api, @token)
  end

  test "put_hint takes nil or a known flavour" do
    assert Registry.put_hint(Registry.with_defaults(), nil).hint == nil

    assert_raise FunctionClauseError, fn ->
      Registry.put_hint(Registry.with_defaults(), Process.get(:hint, :codeberg))
    end
  end

  # FG-5: inspect and JSON encoding of a handle that holds a token show no token (F-I3).
  test "FG-5: a handle shows no token, and its state cannot be JSON-encoded" do
    registry = Registry.register(Registry.with_defaults(), GitHub)

    assert {:ok, {GitHub, state} = handle} =
             Registry.open(registry, "https://github.com/o/n", :api, @token)

    refute inspect(handle) =~ @token
    assert_raise Protocol.UndefinedError, fn -> JSON.encode!(state) end
  end
end
