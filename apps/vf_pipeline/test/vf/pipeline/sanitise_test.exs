defmodule Vf.Pipeline.SanitiseTest do
  use ExUnit.Case, async: true

  alias Vf.Pipeline
  alias Vf.Pipeline.Sanitise

  describe "PL-6: secret values" do
    test "the value after -m is replaced and the flag is kept" do
      assert Pipeline.sanitise(["git", "commit", "-m", "secret"]) == [
               "git",
               "commit",
               "-m",
               "<redacted>"
             ]
    end

    test "every secret flag keeps its name and loses its value" do
      for flag <- ~w(-m --message -F --file --author -c --config-env --data) do
        assert Sanitise.sanitise([flag, "secret"], "relative") == [flag, "<redacted>"]
      end
    end

    test "the --data object of vf debug event is redacted, and the rest of the argv is kept" do
      assert Pipeline.sanitise(["debug", "event", "--data", ~s({"a":"b"})]) ==
               ["debug", "event", "--data", "<redacted>"]

      assert Pipeline.sanitise(["debug", "event", "--data=[1]"]) ==
               ["debug", "event", "--data=<redacted>"]
    end

    test "the --flag=value form is redacted the same way" do
      assert Pipeline.sanitise(["commit", "--message=secret"]) == [
               "commit",
               "--message=<redacted>"
             ]

      assert Pipeline.sanitise(["--author=Name <a@b.c>"]) == ["--author=<redacted>"]
    end

    test "a secret flag with no value after it is left as it is" do
      assert Pipeline.sanitise(["git", "commit", "-m"]) == ["git", "commit", "-m"]
    end

    test "the other arguments are kept" do
      assert Pipeline.sanitise(["status", "--short"]) == ["status", "--short"]
    end

    test "I5: a redacted value never appears in the result" do
      result = Pipeline.sanitise(["commit", "-m", "hunter2", "--author", "hunter2"])
      refute Enum.any?(result, &(&1 =~ "hunter2"))
    end
  end

  describe "PL-7: URL userinfo" do
    test "the userinfo of a URL is stripped" do
      assert Pipeline.sanitise(["clone", "https://user:token@github.com/o/r.git"]) ==
               ["clone", "https://github.com/o/r.git"]
    end

    test "the userinfo inside a flag value is stripped" do
      assert Pipeline.sanitise(["--remote=https://u:p@host/x"]) == ["--remote=https://host/x"]
    end

    test "an address with no scheme and a URL with no userinfo are kept" do
      assert Pipeline.sanitise(["git@github.com:o/r.git", "https://github.com/o/r"]) ==
               ["git@github.com:o/r.git", "https://github.com/o/r"]
    end
  end

  describe "PL-8: send_file_paths" do
    test "with none, an argument that holds a path becomes <path>" do
      assert Pipeline.sanitise(["add", "src/a.ex"], "none") == ["add", "<path>"]
    end

    test "with relative, the paths are kept, and so by default" do
      assert Pipeline.sanitise(["add", "src/a.ex"], "relative") == ["add", "src/a.ex"]
      assert Pipeline.sanitise(["add", "src/a.ex"]) == ["add", "src/a.ex"]
    end
  end
end
