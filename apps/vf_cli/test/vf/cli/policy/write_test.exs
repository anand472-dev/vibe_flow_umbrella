defmodule Vf.CLI.Policy.WriteTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport, only: [tmp: 1, run_action: 4, write!: 3]

  alias Vf.CLI.Policy.{Get, Write}
  alias Vf.Config
  alias Vf.TestRepo

  @defaults ["\\.md$", "\\.txt$", "\\.json$", "\\.toml$"]

  setup do
    %{repo: TestRepo.copy(Path.join(tmp("write"), "repo"))}
  end

  # A user config directory that does not exist yet, so a write creates it.
  defp env, do: %{"HOME" => tmp("home"), "XDG_CONFIG_HOME" => Path.join(tmp("base"), "xdg")}

  defp run_write(repo, env, args), do: Write.run(["policy" | args], repo, env)

  defp namespaced(repo), do: TestRepo.git!(repo, ["config", "--local", "vf.namespace", "vf"])

  defp put_user(env, content, name \\ "vibeflow.json") do
    path = Path.join(Path.dirname(Config.user_file(env)), name)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
    path
  end

  defp read_user(env), do: env |> Config.user_file() |> File.read!() |> JSON.decode!()

  test "neither user file exists: set creates vibeflow.json, nested under the namespace", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5000"]) == {0, "", ""}

    assert read_user(env) == %{"vf" => %{"commit" => %{"max_lines" => 5000}}}
    assert File.ls!(Path.dirname(Config.user_file(env))) == ["vibeflow.json"]

    assert run_action(Get, ["policy", "get", "commit.max_lines"], ctx.repo, env) ==
             {0, "5000 (user)\n", ""}
  end

  test "set stores a value as its key types it", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["set", "branches.linear", "false"]) == {0, "", ""}
    assert run_write(ctx.repo, env, ["set", "coverage.lines", "98"]) == {0, "", ""}
    assert run_write(ctx.repo, env, ["set", "just.check_recipe", "lint"]) == {0, "", ""}

    assert read_user(env) == %{
             "vf" => %{
               "branches" => %{"linear" => false},
               "coverage" => %{"lines" => 98.0},
               "just" => %{"check_recipe" => "lint"}
             }
           }
  end

  test "nested objects survive a set, and only the key that is set changes", ctx do
    namespaced(ctx.repo)
    env = env()
    sinks = [%{"name" => "local", "kind" => "otlp"}]

    put_user(
      env,
      JSON.encode!(%{
        "vf" => %{
          "sinks" => sinks,
          "commit" => %{"max_lines" => 200, "message" => %{"style" => "plain"}},
          "release" => %{"type" => "npm"}
        },
        "other" => %{"commit" => %{"max_lines" => 7}}
      })
    )

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "300"]) == {0, "", ""}

    assert read_user(env) == %{
             "vf" => %{
               "sinks" => sinks,
               "commit" => %{"max_lines" => 300, "message" => %{"style" => "plain"}},
               "release" => %{"type" => "npm"}
             },
             "other" => %{"commit" => %{"max_lines" => 7}}
           }
  end

  test "a value that the key rejects is exit 2 with the reason, and the file is unchanged", ctx do
    namespaced(ctx.repo)
    env = env()
    path = put_user(env, ~s({"vf": {"commit": {"max_lines": 200}}}))
    before = File.read!(path)

    rejected = [
      {["set", "commit.max_lines", "lots"], "commit.max_lines: expected a whole number"},
      {["set", "git.backend", "bogus"], "git.backend: expected one of: wrapper, cli"},
      {["set", "branches.linear", "maybe"], "branches.linear: expected true or false"},
      {["set", "coverage.lines", "101"], "coverage.lines: expected a number from 0 to 100"},
      {["set", "commit.size_exclude", "not json"],
       "commit.size_exclude: expected a JSON array, such as [\"a\", \"b\"]"},
      {["set", "commit.size_exclude", "[1]"],
       "commit.size_exclude: expected a list of valid regular expressions"}
    ]

    for {args, reason} <- rejected do
      assert run_write(ctx.repo, env, args) == {2, "", "vf policy #{hd(args)}: #{reason}\n"}
    end

    assert File.read!(path) == before
  end

  test "an unknown key is exit 2 for each form, and the file is unchanged", ctx do
    namespaced(ctx.repo)
    env = env()
    path = put_user(env, ~s({"vf": {"commit": {"max_lines": 200}}}))
    before = File.read!(path)

    for args <- [
          ["set", "commit.bogus", "5"],
          ["add", "commit.bogus", "x"],
          ["unset", "commit.bogus"],
          ["set", "forge.transport.publish", "api"]
        ] do
      key = Enum.at(args, 1)

      assert run_write(ctx.repo, env, args) ==
               {2, "", "vf policy #{hd(args)}: unknown key #{key}\n"}
    end

    assert File.read!(path) == before
  end

  test "add appends to a list key, and a value the list already holds changes nothing", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", ".lock$"]) == {0, "", ""}

    assert read_user(env) == %{
             "vf" => %{"commit" => %{"size_exclude" => @defaults ++ [".lock$"]}}
           }

    before = File.read!(Config.user_file(env))
    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", ".lock$"]) == {0, "", ""}
    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", "\\.md$"]) == {0, "", ""}
    assert File.read!(Config.user_file(env)) == before
  end

  test "add starts from the key's default when the user file has no value for it", ctx do
    namespaced(ctx.repo)
    env = env()
    put_user(env, ~s({"vf": {"waka": {"enabled": true}}}))

    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", ".lock$"]) == {0, "", ""}

    assert read_user(env) == %{
             "vf" => %{
               "waka" => %{"enabled" => true},
               "commit" => %{"size_exclude" => @defaults ++ [".lock$"]}
             }
           }
  end

  test "add of a value the default list already holds writes no file", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", "\\.txt$"]) == {0, "", ""}
    refute File.exists?(Config.user_file(env))
  end

  test "add on a key that is not a list is exit 2, and nothing is written", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["add", "commit.max_lines", "5"]) ==
             {2, "", "vf policy add: commit.max_lines is not a list key\n"}

    refute File.exists?(Config.user_file(env))
  end

  test "add refuses a pattern that does not compile, and writes nothing", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", "["]) ==
             {2, "",
              "vf policy add: commit.size_exclude: expected a list of valid regular expressions\n"}

    refute File.exists?(Config.user_file(env))
  end

  test "add refuses a user value that is not a list, and leaves the file as it is", ctx do
    namespaced(ctx.repo)
    env = env()
    path = put_user(env, ~s({"vf": {"commit": {"size_exclude": "x"}}}))
    before = File.read!(path)

    assert run_write(ctx.repo, env, ["add", "commit.size_exclude", "y"]) ==
             {2, "",
              "vf policy add: commit.size_exclude: expected a list of valid regular expressions\n"}

    assert File.read!(path) == before
  end

  test "unset removes the key, and a second unset is exit 0 with a message", ctx do
    namespaced(ctx.repo)
    env = env()

    put_user(
      env,
      ~s({"vf": {"commit": {"max_lines": 200, "message": {"style": "plain"}}, "waka": {"enabled": true}}})
    )

    assert run_write(ctx.repo, env, ["unset", "commit.max_lines"]) == {0, "", ""}

    assert read_user(env) == %{
             "vf" => %{
               "commit" => %{"message" => %{"style" => "plain"}},
               "waka" => %{"enabled" => true}
             }
           }

    assert run_action(Get, ["policy", "get", "commit.max_lines"], ctx.repo, env) ==
             {0, "3000 (default)\n", ""}

    before = File.read!(Config.user_file(env))

    assert run_write(ctx.repo, env, ["unset", "commit.max_lines"]) ==
             {0, "commit.max_lines is not set in the user file; nothing to unset\n", ""}

    assert File.read!(Config.user_file(env)) == before
  end

  test "unset with no user file says the key is not set, and creates no file", ctx do
    namespaced(ctx.repo)
    env = env()

    assert run_write(ctx.repo, env, ["unset", "commit.max_lines"]) ==
             {0, "commit.max_lines is not set in the user file; nothing to unset\n", ""}

    refute File.exists?(Path.dirname(Config.user_file(env)))
  end

  test "both user file names are refused with exit 2, and nothing is written", ctx do
    namespaced(ctx.repo)
    env = env()
    vibeflow = put_user(env, ~s({"vf": {}}))
    vf = put_user(env, ~s({"vf": {"commit": {"max_lines": 1}}}), "vf.json")

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5000"]) ==
             {2, "", "vf policy set: both #{vibeflow} and #{vf} exist; keep only one of them\n"}

    assert run_write(ctx.repo, env, ["unset", "commit.max_lines"]) ==
             {2, "", "vf policy unset: both #{vibeflow} and #{vf} exist; keep only one of them\n"}

    assert File.ls!(Path.dirname(vibeflow)) |> Enum.sort() == ["vf.json", "vibeflow.json"]
    assert File.read!(vibeflow) == ~s({"vf": {}})
    assert File.read!(vf) == ~s({"vf": {"commit": {"max_lines": 1}}})
  end

  test "a vf.json alone is updated, and vibeflow.json is not created", ctx do
    namespaced(ctx.repo)
    env = env()
    vf = put_user(env, ~s({"vf": {"commit": {"max_lines": 1}}}), "vf.json")

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5000"]) == {0, "", ""}

    assert JSON.decode!(File.read!(vf)) == %{"vf" => %{"commit" => %{"max_lines" => 5000}}}
    assert File.ls!(Path.dirname(vf)) == ["vf.json"]

    assert run_action(Get, ["policy", "get", "commit.max_lines"], ctx.repo, env) ==
             {0, "5000 (user)\n", ""}
  end

  test "a scalar on the key's path is kept, and the key is written dotted beside it", ctx do
    namespaced(ctx.repo)
    env = env()
    put_user(env, ~s({"vf": {"commit": 5}}))

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "300"]) == {0, "", ""}
    assert read_user(env) == %{"vf" => %{"commit" => 5, "commit.max_lines" => 300}}
  end

  test "a repository with no namespace, or no repository, is exit 2 and writes nothing", ctx do
    env = env()

    message =
      "vf policy set: no namespace: the user file is read for a repository's namespace; " <>
        "set one with vf init --namespace NAME\n"

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5"]) == {2, "", message}
    assert run_write(tmp("outside"), env, ["set", "commit.max_lines", "5"]) == {2, "", message}
    refute File.exists?(Path.dirname(Config.user_file(env)))
  end

  test "a namespace that the git config and the repository file disagree on is exit 2", ctx do
    namespaced(ctx.repo)
    write!(ctx.repo, ".vibeflow.json", ~s({"namespace": "other"}))
    env = env()

    reason = "vf.namespace is vf in .git/config and other in the repository policy file"

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5"]) ==
             {2, "", "vf policy set: policy: #{inspect({:precondition, reason})}\n"}

    refute File.exists?(Path.dirname(Config.user_file(env)))
  end

  test "a user file that is not valid JSON, or whose namespace is not an object, is refused",
       ctx do
    namespaced(ctx.repo)
    env = env()
    path = put_user(env, "{")

    assert {2, "", err} = run_write(ctx.repo, env, ["set", "commit.max_lines", "5"])
    assert err =~ "vf policy set: policy: {:invalid, "
    assert err =~ "invalid JSON"

    File.write!(path, ~s({"vf": 5}))

    assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5"]) ==
             {2, "",
              "vf policy set: policy: #{inspect({:invalid, path, "the vf object must be a JSON object"})}\n"}

    assert File.read!(path) == ~s({"vf": 5})
  end

  test "a config directory that cannot be written is exit 2, and no temporary file is left",
       ctx do
    namespaced(ctx.repo)
    env = env()
    path = Config.user_file(env)
    dir = Path.dirname(path)
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o500)

    try do
      assert run_write(ctx.repo, env, ["set", "commit.max_lines", "5"]) ==
               {2, "", "vf policy set: cannot write #{path}: permission denied\n"}

      assert File.ls!(dir) == []
    after
      File.chmod!(dir, 0o700)
    end
  end

  test "a form with the wrong arguments is a usage error with exit 2", ctx do
    env = env()

    for args <- [
          ["set", "commit.max_lines"],
          ["add", "commit.size_exclude"],
          ["unset"],
          ["unset", "commit.max_lines", "5"]
        ] do
      [verb | _rest] = args
      usage = %{"set" => "set KEY VALUE", "add" => "add KEY VALUE", "unset" => "unset KEY"}[verb]

      assert run_write(ctx.repo, env, args) == {2, "", "vf policy #{verb}: usage: #{usage}\n"}
    end
  end
end
