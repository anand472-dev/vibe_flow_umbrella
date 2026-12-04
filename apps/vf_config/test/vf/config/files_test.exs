defmodule Vf.Config.FilesTest do
  use ExUnit.Case, async: true

  alias Vf.Config.{Files, TestRepo}

  test "candidates are the vibeflow and vf names, at the root and in .config" do
    assert Files.candidates() == [".vibeflow.json", ".vf.json", ".config/vibeflow.json", ".config/vf.json"]
  end

  test "writes produce the vibeflow name, even when the vf name exists" do
    dir = user_dir()
    File.write!(Path.join(dir, "vf.json"), "{}")

    assert Files.repository_name() == ".vibeflow.json"
    assert Files.user_file(%{"XDG_CONFIG_HOME" => dir}) == Path.join(dir, "vibeflow.json")
  end

  test "read_working reads a file named with the vf name at the root and in .config" do
    root = TestRepo.new()
    TestRepo.write!(root, ".vf.json", ~s({"a": 1}))
    assert Files.read_working(root) == {:ok, %{json: %{"a" => 1}}}

    other = TestRepo.new()
    TestRepo.write!(other, ".config/vf.json", ~s({"b": 2}))
    assert Files.read_working(other) == {:ok, %{json: %{"b" => 2}}}
  end

  test "read_working reads a file named with the vibeflow name at the root" do
    root = TestRepo.new()
    TestRepo.write!(root, ".vibeflow.json", ~s({"a": 1}))

    assert Files.read_working(root) == {:ok, %{json: %{"a" => 1}}}
  end

  test "read_working with both names in one place is a precondition error" do
    root = TestRepo.new()
    TestRepo.write!(root, ".vibeflow.json", "{}")
    TestRepo.write!(root, ".vf.json", "{}")

    assert Files.read_working(root) ==
             {:error, {:precondition, "both .vibeflow.json and .vf.json exist; keep only one of them"}}
  end

  test "read_working names every file that exists when there are three" do
    root = TestRepo.new()
    for name <- [".vibeflow.json", ".vf.json", ".config/vibeflow.json"], do: TestRepo.write!(root, name, "{}")

    assert Files.read_working(root) ==
             {:error,
              {:precondition,
               "both .vibeflow.json, .vf.json and .config/vibeflow.json exist; keep only one of them"}}
  end

  test "policy_from_texts reads a file named with the vf name at a ref" do
    assert Files.policy_from_texts(%{".vf.json" => ~s({"a": 3})}, "refs/heads/dev") == {:ok, %{json: %{"a" => 3}}}

    assert Files.policy_from_texts(%{".config/vf.json" => ~s({"a": 4})}, "refs/heads/dev") ==
             {:ok, %{json: %{"a" => 4}}}
  end

  test "policy_from_texts with a vf name and a vibeflow name in two places is a precondition error" do
    texts = %{".vf.json" => "{}", ".config/vibeflow.json" => "{}"}

    assert {:error, {:precondition, _message}} = Files.policy_from_texts(texts, "refs/heads/dev")
  end

  test "read_user is nil when neither user file name exists" do
    assert Files.read_user(Path.join(user_dir(), "vibeflow.json")) == {:ok, nil}
  end

  test "read_user reads the vibeflow name, and the vf name when that is the only one" do
    dir = user_dir()
    File.write!(Path.join(dir, "vibeflow.json"), ~s({"a": 1}))
    assert Files.read_user(Path.join(dir, "vibeflow.json")) == {:ok, %{"a" => 1}}

    other = user_dir()
    File.write!(Path.join(other, "vf.json"), ~s({"b": 2}))
    assert Files.read_user(Path.join(other, "vibeflow.json")) == {:ok, %{"b" => 2}}
  end

  test "read_user with both user file names is a precondition error that names both" do
    dir = user_dir()
    vibeflow = Path.join(dir, "vibeflow.json")
    vf = Path.join(dir, "vf.json")
    File.write!(vibeflow, "{}")
    File.write!(vf, "{}")

    assert Files.read_user(vibeflow) ==
             {:error, {:precondition, "both #{vibeflow} and #{vf} exist; keep only one of them"}}
  end

  test "read_user reads only the path it is given when that path is not named vibeflow.json" do
    dir = user_dir()
    File.write!(Path.join(dir, "vf.json"), ~s({"b": 2}))
    assert Files.read_user(Path.join(dir, "custom.json")) == {:ok, nil}

    File.write!(Path.join(dir, "custom.json"), ~s({"c": 3}))
    assert Files.read_user(Path.join(dir, "custom.json")) == {:ok, %{"c" => 3}}
  end

  test "read_user of a user file that cannot be read is unreadable" do
    path = Path.join(user_dir(), "vibeflow.json")
    File.mkdir_p!(path)

    assert Files.read_user(path) == {:error, {:unreadable, path}}
  end

  defp user_dir do
    dir = TestRepo.tmp_path("files_user")
    on_exit(fn -> File.rm_rf!(dir) end)
    File.mkdir_p!(dir)
    dir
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
