defmodule Vf.Flow.FlowConfigTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.{FlowConfig, TestRepo, TopicType}

  setup do
    dir = TestRepo.plain(TestRepo.fresh(TestRepo.scratch(), "repo"))
    %{dir: dir, repo: TestRepo.repo(dir)}
  end

  test "a repository with no gitflow keys has the default model, and is not initialized", %{
    repo: repo
  } do
    assert {:ok, %FlowConfig{initialized: false, base: :dev, types: types}} =
             FlowConfig.load(repo)

    assert types == TopicType.topic_types()
    assert {:error, {:refused, message}} = FlowConfig.load_initialized(repo)
    assert message =~ "run init first"
  end

  test "write_keys and load round-trip the model", %{dir: dir, repo: repo} do
    cfg = %FlowConfig{initialized: true, base: :dev, types: TopicType.topic_types()}

    assert :ok = FlowConfig.write_keys(repo, cfg)
    assert {:ok, ^cfg} = FlowConfig.load(repo)
    assert {:ok, ^cfg} = FlowConfig.load_initialized(repo)
    assert FlowConfig.type(cfg, "release").parent == "master"
    assert FlowConfig.type(cfg, "nope") == nil
    assert TestRepo.config(dir, "^gitflow\\.base$") == [{"gitflow.base", "dev"}]
  end

  test "a model whose base is master reads it as master", %{dir: dir, repo: repo} do
    TestRepo.set_config(dir, "gitflow.initialized", "true")
    TestRepo.set_config(dir, "gitflow.base", "master")

    assert {:ok, %FlowConfig{base: :master, initialized: true}} = FlowConfig.load(repo)
  end

  test "a base that is neither dev nor master is refused", %{dir: dir, repo: repo} do
    TestRepo.set_config(dir, "gitflow.initialized", "true")
    TestRepo.set_config(dir, "gitflow.base", "feature")

    assert {:error, {:usage, message}} = FlowConfig.load(repo)
    assert message =~ "gitflow.base names feature"
  end

  test "a topic type with a missing field is left out of the model", %{dir: dir, repo: repo} do
    TestRepo.set_config(dir, "gitflow.initialized", "true")
    TestRepo.set_config(dir, "gitflow.branch.spike.type", "topic")
    TestRepo.set_config(dir, "gitflow.branch.spike.prefix", "spike/")

    assert {:ok, %FlowConfig{initialized: true, types: []}} = FlowConfig.load(repo)
  end

  test "a topic type without a worktree path takes the default template", %{dir: dir, repo: repo} do
    TestRepo.set_config(dir, "gitflow.initialized", "true")

    for {field, value} <- [
          {"type", "topic"},
          {"prefix", "spike/"},
          {"parent", "dev"},
          {"startpoint", "dev"},
          {"tag", "false"}
        ] do
      TestRepo.set_config(dir, "gitflow.branch.spike.#{field}", value)
    end

    assert {:ok, %FlowConfig{types: [type]}} = FlowConfig.load(repo)
    assert type.name == "spike"
    assert type.worktree_path == ".wt/{{ branch }}"
    assert type.tag == false
  end

  test "branch_name/1 names the two bases" do
    assert FlowConfig.branch_name(:master) == "master"
    assert FlowConfig.branch_name(:dev) == "dev"
  end
end
