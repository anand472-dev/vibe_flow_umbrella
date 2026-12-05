defmodule Vf.Changelog.EntryTest do
  use ExUnit.Case, async: true

  alias Vf.Changelog.Entry

  @topics [:feature, :bugfix, :doc, :test, :ci, :refactor, :chore, :nfr]

  defp attrs(overrides \\ %{}) do
    Map.merge(%{summary: "Add the thing", topic: :feature, pr: 12}, overrides)
  end

  describe "new/1" do
    test "builds an entry with the recorded bump" do
      assert {:ok, %Entry{summary: "Add the thing", bump: :major, topic: :feature, pr: 12}} =
               Entry.new(attrs(%{bump: :major}))
    end

    test "leaves the bump nil when none is recorded" do
      assert {:ok, %Entry{bump: nil}} = Entry.new(attrs())
    end

    test "trims the summary" do
      assert {:ok, %Entry{summary: "Add the thing"}} =
               Entry.new(attrs(%{summary: "  Add the thing\n"}))
    end

    test "accepts every bump" do
      for bump <- [:major, :minor, :patch] do
        assert {:ok, %Entry{bump: ^bump}} = Entry.new(attrs(%{bump: bump}))
      end
    end

    test "accepts every topic" do
      for topic <- @topics do
        assert {:ok, %Entry{topic: ^topic}} = Entry.new(attrs(%{topic: topic}))
      end
    end

    test "rejects a summary that is not a string" do
      assert Entry.new(attrs(%{summary: nil})) == {:error, :invalid_summary}
      assert Entry.new(attrs(%{summary: 42})) == {:error, :invalid_summary}
      assert Entry.new(Map.delete(attrs(), :summary)) == {:error, :invalid_summary}
    end

    test "rejects a blank summary" do
      assert Entry.new(attrs(%{summary: ""})) == {:error, :empty_summary}
      assert Entry.new(attrs(%{summary: " \t "})) == {:error, :empty_summary}
    end

    test "rejects a summary of more than one line" do
      assert Entry.new(attrs(%{summary: "Add\nthe thing"})) == {:error, :multiline_summary}
      assert Entry.new(attrs(%{summary: "Add\rthe thing"})) == {:error, :multiline_summary}
    end

    test "rejects a bump that is not major, minor, patch or nil" do
      assert Entry.new(attrs(%{bump: :medium})) == {:error, :invalid_bump}
      assert Entry.new(attrs(%{bump: "minor"})) == {:error, :invalid_bump}
    end

    test "rejects a topic that is not one of the eight" do
      assert Entry.new(attrs(%{topic: :docs})) == {:error, :invalid_topic}
      assert Entry.new(attrs(%{topic: nil})) == {:error, :invalid_topic}
      assert Entry.new(Map.delete(attrs(), :topic)) == {:error, :invalid_topic}
    end

    test "rejects a PR number that is not a positive integer" do
      for pr <- [0, -1, "12", 1.5, nil] do
        assert Entry.new(attrs(%{pr: pr})) == {:error, :invalid_pr}
      end

      assert Entry.new(Map.delete(attrs(), :pr)) == {:error, :invalid_pr}
    end
  end

  describe "default_bump/1" do
    test "is minor for feature" do
      assert Entry.default_bump(:feature) == :minor
    end

    test "is patch for every other topic" do
      for topic <- @topics -- [:feature] do
        assert Entry.default_bump(topic) == :patch
      end
    end
  end

  describe "lookup/1" do
    test "returns the bump or the topic with that name, as its atom" do
      assert Entry.lookup("minor") == :minor
      assert Entry.lookup("nfr") == :nfr
    end

    test "returns any other name as it is" do
      assert Entry.lookup("Minor") == "Minor"
      assert Entry.lookup("no_such_topic_name") == "no_such_topic_name"
    end
  end
end
