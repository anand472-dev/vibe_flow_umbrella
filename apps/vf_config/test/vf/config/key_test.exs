defmodule Vf.Config.KeyTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Key

  defp spec!(name) do
    {:ok, spec} = Key.lookup(name)
    spec
  end

  test "lookup finds static keys, per-command keys and flow keys" do
    assert %{nullable: true, default: nil} = spec!("commit.message.agent")
    assert %{nullable: false, default: "wrapper"} = spec!("git.backend")
    assert %{name: "git.backend.status", nullable: true, default: nil} = spec!("git.backend.status")
    assert %{name: "forge.transport.log", nullable: true} = spec!("forge.transport.log")
    assert %{name: "flow.topic.feature.prefix", default: "feature"} = spec!("flow.topic.feature.prefix")
  end

  test "waka.enabled is a boolean that defaults to false" do
    assert %{name: "waka.enabled", type: :bool, default: false} = spec!("waka.enabled")
  end

  test "lookup rejects names that are not policy keys" do
    assert Key.lookup("nope") == :error
    assert Key.lookup("git.backend.") == :error
    assert Key.lookup("git.backend.Bad") == :error
    assert Key.lookup("forge.transport.") == :error
    assert Key.lookup("flow.topic.feature") == :error
  end

  test "forge.transport defaults to wrapper, and publish and integrate have no key" do
    assert %{default: "wrapper", nullable: false} = spec!("forge.transport")
    assert Key.lookup("forge.transport.publish") == :error
    assert Key.lookup("forge.transport.integrate") == :error
    assert Key.api_only?("forge.transport.publish")
    assert Key.api_only?("forge.transport.integrate")
    refute Key.api_only?("forge.transport.status")
    refute Key.api_only?("commit.max_lines")
  end

  test "static_defaults lists every static key with its raw default" do
    defaults = Map.new(Key.static_defaults())

    assert defaults["commit.max_lines"] == 3000
    assert defaults["commit.message.agent"] == nil
    assert map_size(defaults) == 33
  end

  test "known agents are the five of design §11.1" do
    assert Key.known_agents() == ["agy", "copilot", "codex", "cursor", "claude"]
  end

  describe "validate" do
    test "booleans, integers, percentages, strings and enums" do
      assert Key.validate(spec!("commit.message.allow_coauthor"), true) == {:ok, {:bool, true}}
      assert Key.validate(spec!("commit.max_lines"), 0) == {:ok, {:int, 0}}
      assert Key.validate(spec!("commit.message.timeout_secs"), 5) == {:ok, {:int, 5}}
      assert Key.validate(spec!("coverage.lines"), 99) == {:ok, {:percent, 99.0}}
      assert Key.validate(spec!("coverage.lines"), 98.5) == {:ok, {:percent, 98.5}}
      assert Key.validate(spec!("just.check_recipe"), "") == {:ok, {:str, ""}}
      assert Key.validate(spec!("compliance.mode"), "strict") == {:ok, {:str, "strict"}}
    end

    test "each type reports what it expects" do
      assert Key.validate(spec!("commit.message.allow_coauthor"), "yes") ==
               {:error, "expected true or false"}

      assert Key.validate(spec!("commit.max_lines"), -1) ==
               {:error, "expected a whole number of 0 or more"}

      assert Key.validate(spec!("commit.message.timeout_secs"), 0) ==
               {:error, "expected a whole number of 1 or more"}

      assert Key.validate(spec!("coverage.lines"), 101) == {:error, "expected a number from 0 to 100"}
      assert Key.validate(spec!("just.check_recipe"), 1) == {:error, "expected a string"}
      assert Key.validate(spec!("compliance.mode"), "loose") == {:error, "expected one of: strict, audit"}
      assert Key.validate(spec!("branches.name_pattern"), "[") == {:error, "expected a valid regular expression"}
      assert Key.validate(spec!("forge.token_env"), "1X") == {:error, "expected a value matching ^[A-Za-z_][A-Za-z0-9_]*$"}
      assert Key.validate(spec!("commit.size_exclude"), "x") == {:error, "expected a list of valid regular expressions"}
      assert Key.validate(spec!("test.env_fingerprint"), [1]) == {:error, "expected a list of strings"}
    end

    test "a null is valid only for a nullable key" do
      assert Key.validate(spec!("commit.message.agent"), nil) == {:ok, nil}
      assert Key.validate(spec!("coverage.lines"), nil) == {:error, "must not be null"}
    end

    test "list keys take lists of strings and regular expressions, and ! re-includes" do
      assert Key.validate(spec!("commit.size_exclude"), ["\\.md$", "!README\\.md$"]) ==
               {:ok, {:list, ["\\.md$", "!README\\.md$"]}}

      assert Key.validate(spec!("commit.size_exclude"), ["!["]) ==
               {:error, "expected a list of valid regular expressions"}

      assert Key.validate(spec!("commit.size_exclude"), [1]) ==
               {:error, "expected a list of valid regular expressions"}

      assert Key.validate(spec!("test.env_fingerprint"), ["A", "B"]) == {:ok, {:list, ["A", "B"]}}
    end

    test "branch references take master, dev, release and support versions" do
      assert {:ok, {:str, "master"}} = Key.validate(spec!("flow.topic.feature.branched_from"), "master")
      assert {:ok, {:str, "dev"}} = Key.validate(spec!("flow.topic.feature.branched_from"), "dev")
      assert {:ok, _} = Key.validate(spec!("flow.topic.feature.branched_from"), "release/v1.2")
      assert {:ok, _} = Key.validate(spec!("flow.topic.feature.branched_from"), "support/v2")
      assert {:error, _} = Key.validate(spec!("flow.topic.feature.branched_from"), "release/x")
      assert {:error, _} = Key.validate(spec!("flow.topic.feature.branched_from"), 7)
    end
  end

  describe "from_string" do
    test "text is converted to the type of the key" do
      assert Key.from_string(spec!("commit.message.allow_coauthor"), "true") == {:ok, true}
      assert Key.from_string(spec!("commit.message.allow_coauthor"), "false") == {:ok, false}
      assert Key.from_string(spec!("commit.max_lines"), "500") == {:ok, 500}
      assert Key.from_string(spec!("coverage.lines"), "98.5") == {:ok, 98.5}
      assert Key.from_string(spec!("coverage.lines"), "99") == {:ok, 99.0}
      assert Key.from_string(spec!("test.env_fingerprint"), ~s(["A"])) == {:ok, ["A"]}
      assert Key.from_string(spec!("just.check_recipe"), "x y") == {:ok, "x y"}
    end

    test "text that does not fit the type is an error" do
      assert Key.from_string(spec!("commit.message.allow_coauthor"), "yes") == {:error, "expected true or false"}
      assert Key.from_string(spec!("commit.max_lines"), "lots") == {:error, "expected a whole number"}
      assert Key.from_string(spec!("coverage.lines"), "high") == {:error, "expected a number from 0 to 100"}
      assert {:error, message} = Key.from_string(spec!("test.env_fingerprint"), "A")
      assert message =~ "JSON array"
    end

    test "an empty text is unset for a nullable key only" do
      assert Key.from_string(spec!("commit.message.agent"), "") == {:ok, nil}
      assert Key.from_string(spec!("commit.max_lines"), "") == {:error, "expected a whole number"}
    end
  end
end
