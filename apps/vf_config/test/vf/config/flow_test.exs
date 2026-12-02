defmodule Vf.Config.FlowTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Flow

  test "spec gives the type and default of a flow field" do
    assert {:ok, %{name: "flow.base.dev.tag", type: :bool, default: true, nullable: false}} =
             Flow.spec("base.dev.tag")

    assert {:ok, %{type: {:enum, ["ff", "rebase"]}, default: "ff"}} =
             Flow.spec("topic.feature.upstream_strategy")

    assert {:ok, %{type: {:enum, ["major", "minor", "patch"]}, default: "minor"}} =
             Flow.spec("topic.feature.default_version_bump")

    assert {:ok, %{type: {:enum, ["major", "minor", "patch"]}, default: "patch"}} =
             Flow.spec("topic.bugfix.default_version_bump")

    assert {:ok, %{type: :regex}} = Flow.spec("topic.feature.format")
    assert {:ok, %{type: :str, default: "release"}} = Flow.spec("release.release.prefix")
    assert {:ok, %{type: :branch_ref, default: "dev"}} = Flow.spec("release.release.branched_from")
    assert {:ok, %{default: "master"}} = Flow.spec("support.support.integrate_into")
  end

  test "spec rejects a root branch other than master, and a field the class does not have" do
    assert Flow.spec("root.master.tag") |> elem(0) == :ok
    assert Flow.spec("root.trunk.tag") == :error
    assert Flow.spec("base.dev.prefix") == :error
    assert Flow.spec("topic.feature.nope") == :error
    assert Flow.spec("other.x.tag") == :error
    assert Flow.spec("topic.feature") == :error
    assert Flow.spec("topic..tag") == :error
  end

  test "defaults of support, release and base branches" do
    assert {:ok, %{default: "dev"}} = Flow.spec("release.release.branched_from")
    assert {:ok, %{default: "master"}} = Flow.spec("base.ops.branched_from")
    assert {:ok, %{default: false}} = Flow.spec("topic.feature.tag")
    assert {:ok, %{default: true}} = Flow.spec("support.support.tag")
    assert {:ok, %{default: false}} = Flow.spec("base.dev.worktree")
    assert {:ok, %{default: true}} = Flow.spec("topic.ci.worktree")
  end

  test "branches adds the branches a key names to the default branches, once" do
    branches = Flow.branches(["flow.topic.hotfix.prefix", "flow.topic.hotfix", "commit.max_lines", "flow.topic"])

    assert {"topic", "hotfix"} in branches
    assert {"topic", "feature"} in branches
    assert Enum.count(branches, &(&1 == {"topic", "hotfix"})) == 1
    refute {"topic", nil} in branches
  end

  test "default_pairs gives every field of every valid branch and skips invalid ones" do
    pairs = Map.new(Flow.default_pairs([{"root", "master"}, {"root", "trunk"}, {"topic", ""}, {"base", "ops"}]))

    assert pairs["flow.root.master.tag"] == true
    assert pairs["flow.base.ops.branched_from"] == "master"
    refute Map.has_key?(pairs, "flow.root.trunk.tag")
    refute Map.has_key?(pairs, "flow.base.ops.prefix")
    assert map_size(pairs) == 4 + 6
  end

  test "declaration? is true only for a key with exactly two parts after flow" do
    assert Flow.declaration?("flow.topic.hotfix")
    refute Flow.declaration?("flow.topic.hotfix.prefix")
    refute Flow.declaration?("flow.topic")
    refute Flow.declaration?("commit.max_lines")
  end
end
