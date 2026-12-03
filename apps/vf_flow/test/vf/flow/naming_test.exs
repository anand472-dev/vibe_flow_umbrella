defmodule Vf.Flow.NamingTest do
  use ExUnit.Case, async: true

  alias Vf.Flow.{FlowConfig, Naming, TestRepo, TopicType}

  @cfg %FlowConfig{initialized: true, base: :dev, types: TopicType.topic_types()}

  describe "resolve/3" do
    test "a topic reference gives its type and its slug" do
      assert {:ok, %TopicType{name: "feature"}, "x-y"} =
               Naming.resolve(@cfg, TestRepo.policy(), "feature/x-y")
    end

    test "a versioned type named alone gives no slug, so the version is picked later" do
      assert {:ok, %TopicType{name: "release"}, nil} =
               Naming.resolve(@cfg, TestRepo.policy(), "release")
    end

    test "a type that needs a name, named alone, is a usage error" do
      assert {:error, {:usage, message}} = Naming.resolve(@cfg, TestRepo.policy(), "feature")
      assert message =~ "needs a name"
    end

    test "a reference with no topic prefix is a usage error" do
      assert {:error, {:usage, message}} = Naming.resolve(@cfg, TestRepo.policy(), "dev")
      assert message =~ "does not start with a topic prefix"
    end

    test "a prefix with nothing after it is a usage error" do
      assert {:error, {:usage, message}} = Naming.resolve(@cfg, TestRepo.policy(), "feature/")
      assert message =~ "has no name after feature/"
    end

    test "a slug that does not match branches.name_pattern is a usage error naming the key (FB-5)" do
      assert {:error, {:usage, message}} =
               Naming.resolve(@cfg, TestRepo.policy(), "feature/Bad_Name")

      assert message == "Bad_Name does not match branches.name_pattern"
    end

    test "the policy sets the slug pattern" do
      policy = TestRepo.policy(%{"branches.name_pattern" => {:str, "^[A-Z_]+$"}})

      assert {:ok, _type, "BAD_NAME"} = Naming.resolve(@cfg, policy, "feature/BAD_NAME")
      assert {:error, {:usage, _message}} = Naming.resolve(@cfg, policy, "feature/x-y")
    end

    test "a version of a versioned type matches branches.version_pattern" do
      assert {:ok, _type, "v1.2.3"} = Naming.resolve(@cfg, TestRepo.policy(), "release/v1.2.3")

      assert {:error, {:usage, message}} = Naming.resolve(@cfg, TestRepo.policy(), "release/1.2")
      assert message == "1.2 does not match branches.version_pattern"
    end
  end

  describe "next_version/3" do
    test "with no version tag, a release is v0.1.0 and a hotfix is v0.0.1" do
      release = Enum.find(TopicType.topic_types(), &(&1.name == "release"))
      hotfix = Enum.find(TopicType.topic_types(), &(&1.name == "hotfix"))

      assert Naming.next_version(release, [], TestRepo.policy()) == "v0.1.0"
      assert Naming.next_version(hotfix, ["not-a-version"], TestRepo.policy()) == "v0.0.1"
    end

    test "the newest version tag decides: a release takes the next minor, a hotfix the next patch" do
      release = Enum.find(TopicType.topic_types(), &(&1.name == "release"))
      hotfix = Enum.find(TopicType.topic_types(), &(&1.name == "hotfix"))
      tags = ["v1.2.0", "v1.10.0", "v1.9.3", "junk", "v2.0.0-rc1"]

      assert Naming.next_version(release, tags, TestRepo.policy()) == "v1.11.0"
      assert Naming.next_version(hotfix, tags, TestRepo.policy()) == "v1.10.1"
    end
  end
end
