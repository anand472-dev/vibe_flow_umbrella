defmodule Vf.Config.LayerTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Layer

  test "the last layer that names a key wins, and its source is recorded" do
    layers = [
      {:default, %{"a" => {:int, 1}}},
      {:user, %{"a" => {:int, 2}}},
      {:runtime, %{"a" => {:int, 3}}}
    ]

    {policy, warnings} = Layer.resolve(layers, [])

    assert policy.values == %{"a" => {:int, 3}}
    assert policy.sources == %{"a" => :runtime}
    assert warnings == []
  end

  test "an unset value in a higher layer overrides a set one" do
    layers = [{:default, %{"a" => {:str, "x"}}}, {:repo, %{"a" => nil}}]

    {policy, _warnings} = Layer.resolve(layers, [])

    assert policy.values == %{"a" => nil}
    assert policy.sources == %{"a" => :repo}
  end

  test "a locked key drops the local, .env and runtime values, with a warning for each" do
    layers = [
      {:default, %{"a" => {:int, 1}}},
      {:repo, %{"a" => {:int, 2}}},
      {:local, %{"a" => {:int, 3}}},
      {:dotenv, %{"a" => {:int, 4}}},
      {:runtime, %{"a" => {:int, 5}}}
    ]

    {policy, warnings} = Layer.resolve(layers, ["a"])

    assert policy.values == %{"a" => {:int, 2}}
    assert policy.sources == %{"a" => :repo}
    assert length(warnings) == 3
  end

  test "the repository layer is dropped for agent keys, with a warning" do
    layers = [
      {:default, %{"commit.message.agent" => nil}},
      {:repo, %{"commit.message.agent" => {:str, "claude"}}}
    ]

    {policy, [warning]} = Layer.resolve(layers, [])

    assert policy.values == %{"commit.message.agent" => nil}
    assert policy.sources == %{"commit.message.agent" => :default}
    assert warning =~ "not read from the repository policy file"
  end

  test "a repository agent value equal to the default is dropped without a warning" do
    layers = [
      {:default, %{"commit.message.assume_consent" => {:bool, false}}},
      {:repo, %{"commit.message.assume_consent" => {:bool, false}}}
    ]

    assert {policy, []} = Layer.resolve(layers, [])
    assert policy.sources == %{"commit.message.assume_consent" => :default}
  end

  test "a key whose every candidate is dropped is absent from the policy" do
    layers = [{:local, %{"git.backend.status" => {:str, "cli"}}}]

    {policy, [_warning]} = Layer.resolve(layers, ["git.backend.status"])

    assert policy.values == %{}
  end
end
