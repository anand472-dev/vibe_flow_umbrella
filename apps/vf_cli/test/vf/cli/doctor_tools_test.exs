defmodule Vf.CLI.Doctor.ToolsTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.Doctor.Tools
  alias Vf.Config.Loaded
  alias Vf.Config.Policy

  test "at_least? compares dotted versions, and a missing patch counts as 0" do
    assert Tools.at_least?("2.54.0", "2.54")
    assert Tools.at_least?("2.55", "2.54.0")
    assert Tools.at_least?("3.0.0", "2.99.99")
    refute Tools.at_least?("2.53.9", "2.54")
    refute Tools.at_least?("1.9", "1.10")
  end

  test "on_path finds an executable in the PATH of the environment, and nil when there is none" do
    dir = bin(%{"tool" => "tool 1.0"})

    assert Tools.on_path("tool", %{"PATH" => dir}) == Path.join(dir, "tool")
    assert Tools.on_path("tool", %{"PATH" => tmp("empty")}) == nil
    assert Tools.on_path("tool", %{}) == nil
  end

  test "version_check passes at the minimum, and reports an older or unreadable version" do
    dir = bin(%{"tool" => "tool 1.58.0", "old" => "tool 1.2.0", "junk" => "no digits"})
    pattern = ~r/tool (\d+\.\d+(?:\.\d+)?)/

    assert Tools.version_check("tool", Path.join(dir, "tool"), pattern, "1.58", older: :fail, unreadable: :warn) ==
             {:pass, "tool 1.58.0 (minimum 1.58)"}

    assert Tools.version_check("tool", Path.join(dir, "old"), pattern, "1.58", older: :warn, unreadable: :warn) ==
             {:warn, "tool 1.2.0 is older than the minimum 1.58"}

    assert {:fail, message} =
             Tools.version_check("tool", Path.join(dir, "junk"), pattern, "1.58", older: :fail, unreadable: :fail)

    assert message =~ "tool: could not read the version from"
  end

  test "version_check treats a program that exits non-zero as unreadable" do
    dir = tmp("bin")
    path = Path.join(dir, "broken")
    File.write!(path, "#!/bin/sh\nexit 3\n")
    File.chmod!(path, 0o755)

    assert {:warn, message} =
             Tools.version_check("broken", path, ~r/(\d+\.\d+)/, "1.0", older: :fail, unreadable: :warn)

    assert message =~ "could not read the version"
  end

  test "just_checks is empty without a loaded policy" do
    assert Tools.just_checks(tmp("outside"), nil, %{}) == []
  end

  test "just_checks with a broken repository does not look for a justfile" do
    loaded = loaded(%{})

    assert Tools.just_checks(:broken, loaded, %{"PATH" => ""}) == []
  end

  test "agent_checks names an unknown agent as a WARN, not a crash" do
    loaded = loaded(%{"commit.message.agent" => {:str, "copilot"}})

    assert Tools.agent_checks(loaded, %{}, Tools.agents()) ==
             [{:warn, "commit-message agent copilot has no adapter in this build; not checked"}]
  end

  test "agents lists the built-in agents by name" do
    assert Map.keys(Tools.agents()) |> Enum.sort() == ["agy", "claude", "codex"]
  end

  test "min_git is the minimum git version" do
    assert Tools.min_git() == "2.54"
  end

  defp loaded(values) do
    sources = Map.new(values, fn {key, _value} -> {key, :user} end)
    %Loaded{policy: %Policy{values: values, sources: sources}, warnings: []}
  end
end
