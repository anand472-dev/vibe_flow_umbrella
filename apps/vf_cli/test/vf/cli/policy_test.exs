# Not async: the run captures standard error, which is one device shared by the whole VM.
defmodule Vf.CLI.PolicyTest do
  use ExUnit.Case

  import Vf.CLI.TestSupport

  alias Vf.CLI.Policy
  alias Vf.CLI.Policy.{Get, List}
  alias Vf.Config
  alias Vf.Config.{Files, Key}
  alias Vf.TestRepo

  @size_exclude ["\\.md$", "\\.txt$", "\\.json$", "\\.toml$"]

  setup do
    %{repo: TestRepo.copy(Path.join(tmp("policy"), "repo"))}
  end

  # The environment of a policy run: fresh HOME and XDG_CONFIG_HOME, and the user file when given.
  defp policy_env(user_document \\ nil) do
    env = %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => tmp("xdg")}

    if user_document do
      path = Config.user_file(env)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, JSON.encode!(user_document))
    end

    env
  end

  defp list(repo, env), do: run_action(List, ["policy", "list"], repo, env)
  defp get(repo, env, key), do: run_action(Get, ["policy", "get", key], repo, env)

  # The namespace is what reads the user file and the runtime variables.
  defp namespaced(repo), do: TestRepo.git!(repo, ["config", "--local", "vf.namespace", "vf"])

  # The value column of the `list` line of a key, or nil when the key is not listed.
  defp listed(out, key) do
    case Regex.run(~r/^#{Regex.escape(key)} +(.*)$/m, out) do
      [_line, value] -> value
      nil -> nil
    end
  end

  test "list prints every static key once, in key order, with its effective value", ctx do
    assert {0, out, ""} = list(ctx.repo, policy_env())

    keys = for line <- String.split(out, "\n", trim: true), do: hd(String.split(line))

    assert keys == Enum.sort(keys)
    assert keys == Enum.uniq(keys)

    for {name, _default} <- Key.static_defaults(), do: assert(name in keys, name)

    assert listed(out, "commit.max_lines") == "3000"
    assert listed(out, "commit.message.agent") == "unset"
    assert listed(out, "coverage.lines") == "99.0"
    assert listed(out, "commit.size_exclude") == inspect(@size_exclude)
    assert listed(out, "waka.enabled") == "false"
    assert listed(out, "privacy.send_file_paths") == "relative"
  end

  test "get prints the value and the default layer of a key that is not set", ctx do
    assert get(ctx.repo, policy_env(), "commit.max_lines") == {0, "3000 (default)\n", ""}
  end

  test "get prints unset for a per-command key that is not set", ctx do
    assert get(ctx.repo, policy_env(), "git.backend.status") == {0, "unset (default)\n", ""}
  end

  test "get shows a list and a percent value as the policy holds them", ctx do
    assert get(ctx.repo, policy_env(), "commit.size_exclude") ==
             {0, "#{inspect(@size_exclude)} (default)\n", ""}

    assert get(ctx.repo, policy_env(), "coverage.lines") == {0, "99.0 (default)\n", ""}
  end

  test "each layer that sets a key is named as its source", ctx do
    namespaced(ctx.repo)
    user = %{"vf" => %{"commit" => %{"max_lines" => 200}}}

    assert get(ctx.repo, policy_env(user), "commit.max_lines") == {0, "200 (user)\n", ""}

    TestRepo.git!(ctx.repo, ["config", "--local", "vf.commit.max-lines", "100"])
    assert get(ctx.repo, policy_env(user), "commit.max_lines") == {0, "100 (local)\n", ""}

    write!(ctx.repo, ".env", "VF__COMMIT__MAX_LINES=400\n")
    assert get(ctx.repo, policy_env(user), "commit.max_lines") == {0, "400 (dotenv)\n", ""}

    runtime = Map.put(policy_env(user), "VF__COMMIT__MAX_LINES", "300")
    assert get(ctx.repo, runtime, "commit.max_lines") == {0, "300 (runtime)\n", ""}
  end

  test "the repository policy file is the repo layer", ctx do
    document = %{"namespace" => "vf", "commit" => %{"max_lines" => 500}}
    write!(ctx.repo, hd(Files.candidates()), JSON.encode!(document))

    assert get(ctx.repo, policy_env(), "commit.max_lines") == {0, "500 (repo)\n", ""}
  end

  test "a key that is not a policy key is refused with exit 2, before anything is shown", ctx do
    assert get(ctx.repo, policy_env(), "commit.bogus") ==
             {2, "", "vf policy get: unknown key commit.bogus\n"}
  end

  test "a value that does not fit its key stops the run with the reason, exit 2", ctx do
    namespaced(ctx.repo)
    TestRepo.git!(ctx.repo, ["config", "--local", "vf.commit.max-lines", "lots"])

    reason = ~s|{:invalid, "commit.max_lines", "expected a whole number"}|

    assert list(ctx.repo, policy_env()) == {2, "", "vf policy list: policy: #{reason}\n"}

    assert get(ctx.repo, policy_env(), "commit.max_lines") ==
             {2, "", "vf policy get: policy: #{reason}\n"}
  end

  test "a read is traced, so its run writes one batch to the spool", ctx do
    assert {0, _out, ""} = list(ctx.repo, policy_env())
    assert_received {:batch, [_trace]}

    assert {0, _out, ""} = get(ctx.repo, policy_env(), "commit.max_lines")
    assert_received {:batch, [_trace]}
  end

  test "set, add and unset are refused as not built yet, with exit 2, and nothing is recorded" do
    for verb <- ~w(set add unset) do
      assert Policy.refuse(["policy", verb, "commit.max_lines", "5"]) ==
               {2, "", "vf policy: #{verb}: not built yet\n"}
    end

    refute_received {:batch, _batch}
  end

  test "a bare policy, or a verb that is not known, is a usage error with exit 2" do
    for argv <- [["policy"], ["policy", "frobnicate"]] do
      assert Policy.refuse(argv) == {2, "", "vf policy: usage: list | get KEY\n"}, inspect(argv)
    end
  end

  test "the usage of each read is a refusal with exit 2", ctx do
    env = policy_env()

    assert run_action(List, ["policy", "list", "all"], ctx.repo, env) ==
             {2, "", "vf policy list: takes no arguments\n"}

    assert run_action(Get, ["policy", "get"], ctx.repo, env) ==
             {2, "", "vf policy get: usage: get KEY\n"}
  end

  test "outside a repository is refused with exit 2, before the policy is read", _ctx do
    assert list(tmp("outside"), policy_env()) ==
             {2, "", "vf policy list: not in a git repository\n"}
  end
end
