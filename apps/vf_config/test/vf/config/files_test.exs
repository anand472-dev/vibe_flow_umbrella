defmodule Vf.Config.FilesTest do
  use ExUnit.Case, async: true

  alias Vf.Config.{Files, TestRepo}

  test "candidates are the two repository policy file places" do
    assert Files.candidates() == [".vibeflow.json", ".config/vibeflow.json"]
  end

  test "read_json gives nil for a missing file and the object otherwise" do
    assert Files.read_json(TestRepo.missing_user_file()) == {:ok, nil}

    path = TestRepo.user_file!(%{"a" => 1})
    assert Files.read_json(path) == {:ok, %{"a" => 1}}
  end

  test "read_json of a file that is not an object is invalid" do
    path = TestRepo.user_file!(%{})
    File.write!(path, "[]")

    assert Files.read_json(path) == {:error, {:invalid, path, "the top level must be a JSON object"}}
  end

  test "describe_decode_error names the line and column of a position" do
    assert Files.describe_decode_error("{\n  x", {:unexpected_end, 5}) =~ "line 2, column 4"
    assert Files.describe_decode_error("{\n  x", {:invalid_byte, 0, 120}) =~ "line 1, column 1"
  end

  test "describe_decode_error gives the reason alone when there is no position" do
    assert Files.describe_decode_error("{", :oops) == "invalid JSON: :oops"
    assert Files.describe_decode_error("{", {:oops, "x", "y"}) == ~s(invalid JSON: {:oops, "x", "y"})
  end

  test "read_working is nil when neither file exists" do
    assert Files.read_working(TestRepo.new()) == {:ok, nil}
  end

  test "read_working decodes the file in the working tree" do
    root = TestRepo.new()
    TestRepo.write!(root, ".config/vibeflow.json", ~s({"a": 1}))

    assert Files.read_working(root) == {:ok, %{json: %{"a" => 1}}}
  end

  test "read_working names the file in an error" do
    root = TestRepo.new()
    TestRepo.write!(root, ".vibeflow.json", "{")

    assert {:error, {:invalid, path, message}} = Files.read_working(root)
    assert path == Path.join(root, ".vibeflow.json")
    assert message =~ "invalid JSON"
  end

  test "a repository policy file that cannot be read is unreadable" do
    root = TestRepo.new()
    path = Path.join(root, ".vibeflow.json")
    TestRepo.write!(root, ".vibeflow.json", "{}")
    File.chmod!(path, 0o000)
    on_exit(fn -> File.chmod(path, 0o644) end)

    assert Files.read_working(root) == {:error, {:unreadable, path}}
  end

  test "policy_from_texts chooses the one file present at a ref" do
    assert Files.policy_from_texts(%{}, "refs/heads/dev") == {:ok, nil}
    assert Files.policy_from_texts(%{".vibeflow.json" => ~s({"a": 2})}, "refs/heads/dev") == {:ok, %{json: %{"a" => 2}}}

    assert {:error, {:invalid, ".vibeflow.json at refs/heads/dev", message}} =
             Files.policy_from_texts(%{".vibeflow.json" => "nope"}, "refs/heads/dev")

    assert message =~ "invalid JSON"
  end

  test "policy_from_texts with both files is a precondition error" do
    texts = %{".vibeflow.json" => "{}", ".config/vibeflow.json" => "{}"}

    assert {:error, {:precondition, _message}} = Files.policy_from_texts(texts, "refs/heads/dev")
  end

  test "user_file follows the XDG and home rules" do
    assert Files.user_file(%{"XDG_CONFIG_HOME" => "/xdg"}) == "/xdg/vibeflow.json"
    assert Files.user_file(%{"HOME" => "/h"}) == "/h/.config/vibeflow.json"
  end
end
