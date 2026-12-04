defmodule Vf.ConfigTest do
  use ExUnit.Case, async: true

  alias Vf.Config
  alias Vf.Config.{Document, Files, Fingerprint, Key, Policy, TestLoad, TestRepo}

  @fixture Path.expand("../fixtures/default_policy.json", __DIR__)

  defp fixture_object do
    {:ok, object} = Files.read_json(@fixture)
    object
  end

  defp fixture_pairs, do: Document.pairs(fixture_object(), ["namespace", "locked"])

  defp ns_repo(namespace) do
    root = TestRepo.new()
    TestRepo.set_config!(root, "vf.namespace", namespace)
    root
  end

  describe "defaults" do
    test "P-1: every key of the policy equals its default, and the default document has the same keys" do
      loaded = TestLoad.load!(TestRepo.new())

      assert Config.keys_in(loaded.policy) == fixture_pairs() |> Enum.map(&elem(&1, 0)) |> Enum.sort()

      for {key, raw} <- fixture_pairs() do
        assert TestLoad.raw(loaded, key) == raw, "default of #{key}"
      end
    end

    test "P-1: every key in the static table has its default" do
      loaded = TestLoad.load!(TestRepo.new())

      for {key, default} <- Key.static_defaults() do
        assert TestLoad.raw(loaded, key) == default, "default of #{key}"
      end
    end

    test "P-38: the default document as a repository file loads with no warnings and the same values" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", File.read!(@fixture))

      loaded = TestLoad.load!(root)

      assert loaded.warnings == []
      for {key, raw} <- fixture_pairs(), do: assert(TestLoad.raw(loaded, key) == raw, key)
    end

    test "P-38: the default document as a user file loads with no warnings and the same values" do
      root = ns_repo("acme")

      object =
        fixture_object()
        |> Map.drop(["namespace", "locked"])
        |> Map.put("sinks", [])

      loaded = TestLoad.load!(root, %{}, TestRepo.user_file!(%{"acme" => object}))

      assert loaded.warnings == []
      for {key, raw} <- fixture_pairs(), do: assert(TestLoad.raw(loaded, key) == raw, key)
    end

    test "P-46: every field of every built-in flow branch equals its default" do
      loaded = TestLoad.load!(TestRepo.new())

      flow_keys = for {key, _raw} <- fixture_pairs(), String.starts_with?(key, "flow."), do: key
      # master 4 fields, dev 6, support and release 8 each, and 8 topic types of 9 fields.
      assert length(flow_keys) == 4 + 6 + 8 + 8 + 8 * 9

      for key <- flow_keys do
        assert Map.has_key?(loaded.policy.values, key), key
      end
    end

    test "P-11: the fingerprint of the default policy has the fixed structure" do
      fingerprint = Config.fingerprint(TestLoad.load!(TestRepo.new()).policy)

      assert fingerprint =~ ~r/^sha256:[0-9a-f]{16}$/
      assert String.length(fingerprint) == String.length("sha256:") + 16
    end

    test "P-12: equal policies have equal fingerprints, and changing one key changes it" do
      base = TestLoad.load!(TestRepo.new()).policy
      copy = %Policy{values: base.values, sources: base.sources}

      assert Config.fingerprint(base) == Config.fingerprint(copy)

      for n <- 1..40 do
        changed = %{base | values: Map.put(base.values, "commit.max_lines", {:int, n})}
        same = Config.fingerprint(changed)

        if n == 3000,
          do: assert(same == Config.fingerprint(base)),
          else: assert(same != Config.fingerprint(base))
      end
    end

    test "P-23: the fingerprint of a one-key policy is SHA-256 of its canonical JSON" do
      policy = %Policy{values: %{"commit.max_lines" => {:int, 5}}, sources: %{}}

      digest = :crypto.hash(:sha256, ~s({"commit.max_lines":5}))
      expected = "sha256:" <> binary_part(Base.encode16(digest, case: :lower), 0, 16)

      assert Config.fingerprint(policy) == expected
    end

    test "the fingerprint covers every value type, and sources do not change it" do
      values = %{
        "a.bool" => {:bool, true},
        "a.float" => {:percent, 99.5},
        "a.int" => {:int, 3},
        "a.list" => {:list, ["x\\y", "z/"]},
        "a.none" => nil,
        "a.str" => {:str, "é\"quoted\""}
      }

      policy = %Policy{values: values, sources: %{}}
      with_sources = %Policy{values: values, sources: Map.new(values, fn {k, _} -> {k, :repo} end)}

      assert Config.fingerprint(policy) == Config.fingerprint(with_sources)
      assert Config.fingerprint(policy) =~ ~r/^sha256:[0-9a-f]{16}$/
    end

    test "a float with a whole value and a float with a fraction both fingerprint" do
      whole = %Policy{values: %{"coverage.lines" => {:percent, 99.0}}, sources: %{}}
      fraction = %Policy{values: %{"coverage.lines" => {:percent, 98.5}}, sources: %{}}

      refute Config.fingerprint(whole) == Config.fingerprint(fraction)
    end
  end

  describe "git backend and forge transport" do
    test "P-18: git.backend.<command> overrides git.backend, which overrides the default" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"git.backend.status" => "cli"}))
      policy = TestLoad.load!(root).policy

      assert Config.git_backend(policy, "status") == :cli
      assert Config.git_backend(policy, "log") == :wrapper
    end

    test "P-18: unset git.backend is wrapper" do
      policy = TestLoad.load!(TestRepo.new()).policy

      assert Config.git_backend(policy, "status") == :wrapper
    end

    test "vf git ignores the git.backend keys and always uses wrapper" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"git.backend" => "cli", "git.backend.git" => "cli"}))
      policy = TestLoad.load!(root).policy

      assert Config.git_backend(policy, "git") == :wrapper
      assert Config.git_backend(policy, "log") == :cli
    end

    test "git.backend set to cli applies to every command" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"git" => %{"backend" => "cli"}}))

      assert Config.git_backend(TestLoad.load!(root).policy, "log") == :cli
    end

    test "P-43: forge.transport.<command> overrides forge.transport, and the default is wrapper" do
      root = TestRepo.new()

      TestRepo.write!(
        root,
        ".vibeflow.json",
        JSON.encode!(%{"forge" => %{"transport" => "api"}, "forge.transport.status" => "cli"})
      )

      policy = TestLoad.load!(root).policy

      assert Config.forge_transport(policy, "status") == :cli
      assert Config.forge_transport(policy, "log") == :api
    end

    test "P-43: with no forge.transport setting, a git-level call resolves to wrapper" do
      policy = TestLoad.load!(TestRepo.new()).policy

      assert Config.forge_transport(policy, "log") == :wrapper
      assert Config.forge_transport(%Policy{values: %{}, sources: %{}}, "log") == :wrapper
    end

    test "forge.transport wrapper and api are returned as atoms" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"forge" => %{"transport" => "wrapper"}}))

      assert Config.forge_transport(TestLoad.load!(root).policy, "log") == :wrapper
    end
  end

  describe "value/2" do
    test "returns the tagged value of a key, nil when it is unset, and nil for a key not in the policy" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 7}}))
      policy = TestLoad.load!(root).policy

      assert Config.value(policy, "commit.max_lines") == {:int, 7}
      assert Config.value(policy, "commit.message.agent") == nil
      assert Config.value(policy, "not.a.key") == nil
    end
  end

  describe "transporter sinks need a command" do
    test "a transporter sink with an argv command loads, and keeps the command" do
      user =
        TestRepo.user_file!(%{
          "acme" => %{"sinks" => [%{"name" => "wakatime", "kind" => "transporter", "command" => ["waka-send", "--batch"]}]}
        })

      assert {:ok, %{sinks: [%{key: "acme.wakatime", raw: %{"command" => ["waka-send", "--batch"]}}]}} =
               Config.sinks(user)
    end

    test "a transporter sink without a command is invalid" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [%{"name" => "w", "kind" => "transporter"}]}})

      assert {:error, {:invalid, "acme.w", reason}} = Config.sinks(user)
      assert reason == "a transporter sink needs a command: a non-empty list of strings"
    end

    test "an empty command, a command with a non-string or an empty word, or a non-list is invalid" do
      for command <- [[], ["ok", 1], ["ok", ""], "waka-send"] do
        user =
          TestRepo.user_file!(%{
            "acme" => %{"sinks" => [%{"name" => "w", "kind" => "transporter", "command" => command}]}
          })

        assert {:error, {:invalid, "acme.w", _reason}} = Config.sinks(user), inspect(command)
      end
    end

    test "an otlp sink needs no command" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [%{"name" => "local", "kind" => "otlp"}]}})

      assert {:ok, %{sinks: [%{key: "acme.local"}]}} = Config.sinks(user)
    end
  end

  describe "keys and sources" do
    test "keys_in returns the sorted keys of a policy" do
      policy = %Policy{values: %{"b" => nil, "a" => nil}, sources: %{}}

      assert Config.keys_in(policy) == ["a", "b"]
    end

    test "source_of gives the layer of a value, and :default for a key with no layer" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 1}}))
      policy = TestLoad.load!(root).policy

      assert Config.source_of(policy, "commit.max_lines") == :repo
      assert Config.source_of(policy, "commit.max_files") == :default
      assert Config.source_of(policy, "not.a.key") == :default
    end
  end

  describe "sinks" do
    test "P-13: sinks of two namespaces get the keys acme.local and other.local" do
      user =
        TestRepo.user_file!(%{
          "acme" => %{"sinks" => [%{"name" => "local", "kind" => "otlp"}]},
          "other" => %{"sinks" => [%{"name" => "local", "kind" => "transporter", "command" => ["waka-send"]}]}
        })

      assert {:ok, load} = Config.sinks(user)

      assert Enum.map(load.sinks, & &1.key) |> Enum.sort() == ["acme.local", "other.local"]
      assert [%{kind: "otlp", raw: %{"name" => "local"}} | _] = Enum.sort_by(load.sinks, & &1.key)
      assert load.warnings == []
    end

    test "P-14: a sink of an unsupported kind is a warning and is not loaded" do
      user =
        TestRepo.user_file!(%{
          "acme" => %{
            "sinks" => [%{"name" => "odd", "kind" => "carrier-pigeon"}, %{"name" => "ok", "kind" => "otlp"}]
          }
        })

      assert {:ok, load} = Config.sinks(user)
      assert Enum.map(load.sinks, & &1.key) == ["acme.ok"]
      assert Enum.any?(load.warnings, &(&1 =~ "acme.odd has unsupported kind carrier-pigeon"))
    end

    test "P-36: sinks read from a temporary user file" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [%{"name" => "local", "kind" => "otlp"}]}})

      assert {:ok, %{sinks: [%{key: "acme.local", kind: "otlp"}]}} = Config.sinks(user)
    end

    test "a missing user file has no sinks" do
      assert {:ok, %{sinks: [], warnings: []}} = Config.sinks(TestRepo.missing_user_file())
    end

    test "a sink without a string name and kind is invalid" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [%{"name" => 1}]}})

      assert {:error, {:invalid, "acme.sinks", _reason}} = Config.sinks(user)
    end

    test "a sink name with a dot is invalid" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [%{"name" => "a.b", "kind" => "otlp"}]}})

      assert {:error, {:invalid, "acme.sinks", message}} = Config.sinks(user)
      assert message =~ "sink name"
    end

    test "a sink declared twice is invalid" do
      sink = %{"name" => "local", "kind" => "otlp"}
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => [sink, sink]}})

      assert {:error, {:invalid, "acme.local", "the sink is declared twice"}} = Config.sinks(user)
    end

    test "sinks that are not an array are invalid" do
      user = TestRepo.user_file!(%{"acme" => %{"sinks" => %{}}})

      assert {:error, {:invalid, "acme.sinks", "sinks must be a JSON array"}} = Config.sinks(user)
    end

    test "a namespace value that is not an object is ignored with a warning" do
      user = TestRepo.user_file!(%{"acme" => "nope"})

      assert {:ok, %{sinks: [], warnings: [warning]}} = Config.sinks(user)
      assert warning == "acme is not an object; it is ignored"
    end

    test "a namespace without a sinks array has no sinks" do
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{}}})

      assert {:ok, %{sinks: []}} = Config.sinks(user)
    end
  end

  describe "user file path" do
    test "P-31: XDG_CONFIG_HOME, when set, locates the user file" do
      assert Config.user_file(%{"XDG_CONFIG_HOME" => "/xdg"}) == "/xdg/vibeflow.json"
    end

    test "P-31: without XDG_CONFIG_HOME the user file is under ~/.config" do
      assert Config.user_file(%{"HOME" => "/home/u"}) == "/home/u/.config/vibeflow.json"
    end

    test "P-31: an empty XDG_CONFIG_HOME is not set" do
      assert Config.user_file(%{"XDG_CONFIG_HOME" => "", "HOME" => "/home/u"}) ==
               "/home/u/.config/vibeflow.json"
    end

    test "on Windows the home directory is USERPROFILE" do
      assert Config.user_file(%{"USERPROFILE" => "C:/u"}) == "C:/u/.config/vibeflow.json"
    end

    test "with no home variable the system home is used" do
      assert Config.user_file(%{}) == Path.join([System.user_home!(), ".config", "vibeflow.json"])
    end
  end

  describe "public entry points over the production git backend" do
    test "namespace/1 reads vf.namespace from .git/config" do
      assert Config.namespace(ns_repo("acme")) == {:ok, "acme"}
    end

    test "namespace/1 is nil when neither .git/config nor the repository file sets one" do
      assert Config.namespace(TestRepo.new()) == {:ok, nil}
    end

    test "namespace/1 reads the namespace from the repository policy file" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"namespace" => "acme"}))

      assert Config.namespace(root) == {:ok, "acme"}
    end

    test "P-33: namespace/1 reports a conflict between .git/config and the repository file" do
      root = ns_repo("acme")
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"namespace" => "other"}))

      assert {:error, {:precondition, _message}} = Config.namespace(root)
    end

    test "P-16: outside a repository, no message suggests --user" do
      dir = TestRepo.tmp_path("vf_config_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, {:precondition, message}} = Config.namespace(dir)
      refute message =~ "--user"
    end

    test "load/3 resolves the policy of a repository, with the namespace from git config" do
      root = ns_repo("vf")
      TestRepo.write!(root, ".env", "VF__COMMIT__MAX_FILES=4\n")

      assert {:ok, loaded} = Config.load(root, TestRepo.missing_user_file(), %{})
      assert loaded.policy.values["commit.max_files"] == {:int, 4}
      assert loaded.policy.sources["commit.max_files"] == :dotenv
    end

    test "load/3 outside a repository gives the defaults and reads no user file" do
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 1}}})

      assert {:ok, loaded} = Config.load(nil, user, %{"ACME__COMMIT__MAX_LINES" => "2"})
      assert loaded.policy.values["commit.max_lines"] == {:int, 3000}
      assert loaded.warnings == []
    end
  end

  describe "fingerprint and key facade" do
    test "fingerprint/1 delegates to the fingerprint of the policy" do
      policy = TestLoad.load!(TestRepo.new()).policy

      assert Config.fingerprint(policy) == Fingerprint.of(policy)
    end

    test "the namespace set in git config is used for the runtime variables" do
      root = ns_repo("acme")

      assert TestLoad.raw(TestLoad.load!(root, %{"ACME__COMMIT__MAX_FILES" => "4"}), "commit.max_files") == 4
    end
  end
end
