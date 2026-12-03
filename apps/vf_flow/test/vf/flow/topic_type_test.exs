defmodule Vf.Flow.TopicTypeTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.TopicType

  describe "FB-14: topic_types/0 matches D4" do
    test "the table holds the five types, with their parents, start points, prefixes and tags" do
      rows =
        for type <- TopicType.topic_types(),
            do:
              {type.name, type.parent, type.start_point, type.prefix, type.tag,
               type.worktree_path}

      assert rows == [
               {"feature", "dev", "dev", "feature/", false, ".wt/{{ branch }}"},
               {"bugfix", "dev", "dev", "bugfix/", false, ".wt/{{ branch }}"},
               {"release", "master", "dev", "release/", true, ".wt/{{ branch }}"},
               {"hotfix", "master", "master", "hotfix/", true, ".wt/{{ branch }}"},
               {"support", "master", "master", "support/", false, ".wt/{{ branch }}"}
             ]
    end

    test "release and hotfix are the versioned types, and the release raises the minor version" do
      types = TopicType.topic_types()
      named = Map.new(types, &{&1.name, &1})

      assert for(type <- types, TopicType.versioned?(type), do: type.name) == [
               "release",
               "hotfix"
             ]

      assert TopicType.version_bump(named["release"]) == :minor
      assert TopicType.version_bump(named["hotfix"]) == :patch
    end
  end

  describe "for_branch/2" do
    test "the longest matching prefix decides the type" do
      short = %TopicType{name: "short", prefix: "x/"}
      long = %TopicType{name: "long", prefix: "x/y/"}

      assert TopicType.for_branch([short, long], "x/y/z").name == "long"
      assert TopicType.for_branch([short, long], "x/z").name == "short"
    end

    test "a branch with no matching prefix has no type" do
      assert TopicType.for_branch(TopicType.topic_types(), "dev") == nil
    end
  end

  test "worktree_dir/2 puts the branch in the template" do
    type = Enum.find(TopicType.topic_types(), &(&1.name == "feature"))

    assert TopicType.worktree_dir(type, "feature/x-y") == ".wt/feature/x-y"
    assert TopicType.worktree_template() == ".wt/{{ branch }}"
  end
end
