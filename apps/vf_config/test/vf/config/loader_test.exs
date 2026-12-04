defmodule Vf.Config.LoaderTest do
  use ExUnit.Case, async: true

  alias Vf.Config.{Loader, TestLoad, TestRepo}

  defp ns_repo(namespace \\ "acme") do
    root = TestRepo.new()
    TestRepo.set_config!(root, "vf.namespace", namespace)
    root
  end

  defp repo_file(root, document) do
    TestRepo.write!(root, ".vibeflow.json", JSON.encode!(document))
    root
  end

  describe "layers and precedence" do
    test "P-2: the repository file wins over the user file" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{"max_lines" => 100}})
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 200}}})

      loaded = TestLoad.load!(root, %{}, user)

      assert TestLoad.raw(loaded, "commit.max_lines") == 100
      assert TestLoad.value(loaded, "commit.max_lines") == {:int, 100}
      assert TestLoad.load!(root, %{}, user).policy.sources["commit.max_lines"] == :repo
    end

    test "P-3: a locked key ignores the local git config value and warns" do
      root = ns_repo()
      repo_file(root, %{"locked" => ["commit.max_lines"], "commit" => %{"max_lines" => 100}})
      TestRepo.set_config!(root, "vf.commit.max-lines", "999")

      loaded = TestLoad.load!(root)

      assert TestLoad.raw(loaded, "commit.max_lines") == 100
      assert Enum.any?(loaded.warnings, &(&1 =~ "commit.max_lines is locked"))
    end

    test "P-30: a locked key ignores a .env value and warns" do
      root = ns_repo()
      repo_file(root, %{"locked" => ["commit.max_lines"]})
      TestRepo.write!(root, ".env", "ACME__COMMIT__MAX_LINES=500\n")

      loaded = TestLoad.load!(root)

      assert TestLoad.raw(loaded, "commit.max_lines") == 3000
      assert Enum.any?(loaded.warnings, &(&1 =~ "commit.max_lines is locked"))
    end

    test "P-5: a user file without an object for the namespace is not read" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{"other" => %{"commit" => %{"max_lines" => 1}}})

      loaded = TestLoad.load!(root, %{}, user)

      assert TestLoad.raw(loaded, "commit.max_lines") == 3000
      assert loaded.warnings == []
    end

    test "user values apply when the repository sets nothing" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 250}, "sinks" => []}})

      loaded = TestLoad.load!(root, %{}, user)

      assert TestLoad.raw(loaded, "commit.max_lines") == 250
      assert loaded.policy.sources["commit.max_lines"] == :user
    end

    test "the user file is never read without a namespace" do
      root = TestRepo.new()
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 250}}})

      assert TestLoad.raw(TestLoad.load!(root, %{}, user), "commit.max_lines") == 3000
    end

    test "P-6: control variables are never policy and do not warn" do
      root = ns_repo("vf")
      env = %{"VF_NO_FLUSH" => "1", "VF__VERSION" => "0.5.0", "VF__ACTOR_FLAG" => "x"}

      loaded = TestLoad.load!(root, env)

      assert loaded.warnings == []
      plain = TestLoad.load!(root)
      assert loaded.policy.values == plain.policy.values
    end

    test "P-7: a runtime variable in the namespace sets the key" do
      root = ns_repo("acme")

      loaded = TestLoad.load!(root, %{"ACME__COMMIT__MAX_LINES" => "500"})

      assert TestLoad.raw(loaded, "commit.max_lines") == 500
      assert loaded.policy.sources["commit.max_lines"] == :runtime
    end

    test "P-26: .env sets a key, and a runtime variable overrides it" do
      root = ns_repo("vf")
      TestRepo.write!(root, ".env", "VF__COMMIT__MAX_LINES=500\n")

      from_file = TestLoad.load!(root)
      assert TestLoad.raw(from_file, "commit.max_lines") == 500
      assert from_file.policy.sources["commit.max_lines"] == :dotenv

      from_runtime = TestLoad.load!(root, %{"VF__COMMIT__MAX_LINES" => "700"})
      assert TestLoad.raw(from_runtime, "commit.max_lines") == 700
      assert from_runtime.policy.sources["commit.max_lines"] == :runtime
    end

    test "P-29: single-underscore names are not read; the namespaced double-underscore name is" do
      root = ns_repo("acme")
      env = %{"ACME_COMMIT_MAX_LINES" => "500", "ACME__COMMIT__MAX_LINES" => "600"}

      loaded = TestLoad.load!(root, env)

      assert TestLoad.raw(loaded, "commit.max_lines") == 600
    end

    test "P-21: a local vf.* agent is honoured and its source is local" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.commit.message.agent", "claude")

      loaded = TestLoad.load!(root)

      assert TestLoad.value(loaded, "commit.message.agent") == {:str, "claude"}
      assert loaded.policy.sources["commit.message.agent"] == :local
    end

    test "P-19: an agent set in the repository file is ignored with a warning" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{"message" => %{"agent" => "claude"}}})

      loaded = TestLoad.load!(root)

      assert TestLoad.value(loaded, "commit.message.agent") == nil
      assert loaded.policy.sources["commit.message.agent"] == :default
      assert Enum.any?(loaded.warnings, &(&1 =~ "commit.message.agent"))
    end

    test "P-20: assume_consent set in the repository file resolves to false with a warning" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{"message" => %{"assume_consent" => true}}})

      loaded = TestLoad.load!(root)

      assert TestLoad.value(loaded, "commit.message.assume_consent") == {:bool, false}
      assert Enum.any?(loaded.warnings, &(&1 =~ "commit.message.assume_consent"))
    end

    test "P-17: an unknown agent in the user layer is invalid" do
      root = ns_repo()
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"message" => %{"agent" => "gpt"}}}})

      assert {:error, {:invalid, "commit.message.agent", _reason}} = TestLoad.load(root, %{}, user)
    end
  end

  describe "git inputs" do
    test "P-32: .git/config namespace wins and the user file for another namespace is ignored" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{"other" => %{"commit" => %{"max_lines" => 1}}})

      loaded = TestLoad.load!(root, %{}, user)

      assert TestLoad.raw(loaded, "commit.max_lines") == 3000
    end

    test "P-33: a namespace in .git/config that differs from the repository file is a precondition error" do
      root = ns_repo("acme")
      repo_file(root, %{"namespace" => "other"})

      assert {:error, {:precondition, message}} = TestLoad.load(root)
      assert message =~ "vf.namespace"
    end

    test "a namespace in both places that agree loads" do
      root = ns_repo("acme")
      repo_file(root, %{"namespace" => "acme"})

      assert {:ok, _loaded} = TestLoad.load(root)
    end

    test "a namespace from the repository file alone is used" do
      root = TestRepo.new()
      repo_file(root, %{"namespace" => "acme"})
      TestRepo.write!(root, ".env", "ACME__COMMIT__MAX_LINES=42\n")

      assert TestLoad.raw(TestLoad.load!(root), "commit.max_lines") == 42
    end

    test "P-28: a namespace with an underscore is invalid" do
      root = TestRepo.new()
      repo_file(root, %{"namespace" => "my_ns"})

      assert {:error, {:invalid, "vf.namespace", _reason}} = TestLoad.load(root)
    end

    test "an invalid namespace in .git/config is invalid" do
      root = ns_repo("My-NS")

      assert {:error, {:invalid, "vf.namespace", _reason}} = TestLoad.load(root)
    end

    test "a namespace in the repository file that is not a string is invalid" do
      root = TestRepo.new()
      repo_file(root, %{"namespace" => 5})

      assert {:error, {:invalid, "vf.namespace", _reason}} = TestLoad.load(root)
    end

    test "P-8: a linked worktree reads the repository file from the base tip" do
      root = TestRepo.new()
      TestRepo.commit!(root, "policy", %{".vibeflow.json" => JSON.encode!(%{"commit" => %{"max_lines" => 100}, "locked" => ["commit.max_lines"]})})
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "master")
      worktree = TestRepo.worktree!(root, "feature/x")
      TestRepo.write!(worktree, ".vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 999}}))

      assert TestLoad.raw(TestLoad.load!(worktree), "commit.max_lines") == 100
    end

    test "P-9: without a base key, a worktree reads the working tree" do
      root = TestRepo.new()
      TestRepo.commit!(root, "policy", %{".vibeflow.json" => JSON.encode!(%{"commit" => %{"max_lines" => 100}})})
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 999}}))

      assert TestLoad.raw(TestLoad.load!(root), "commit.max_lines") == 999
    end

    test "P-10: a base key whose base branch is missing is a precondition error" do
      root = TestRepo.new()
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "missing")
      worktree = TestRepo.worktree!(root, "feature/x")

      assert {:error, {:precondition, message}} = TestLoad.load(worktree)
      assert message =~ "missing"
    end

    test "a stopped rebase reads the base tip of its branch" do
      root = TestRepo.new()
      TestRepo.commit!(root, "policy", %{".vibeflow.json" => JSON.encode!(%{"commit" => %{"max_lines" => 100}})})
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "master")
      TestRepo.write!(root, ".vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 999}}))
      rebase = Path.join([root, ".git", "rebase-merge"])
      File.mkdir_p!(rebase)
      File.write!(Path.join(rebase, "head-name"), "refs/heads/feature/x\n")

      assert TestLoad.raw(TestLoad.load!(root), "commit.max_lines") == 100
    end

    test "a base tip without a policy file gives the defaults" do
      root = TestRepo.new()
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "master")
      worktree = TestRepo.worktree!(root, "feature/x")

      assert TestLoad.raw(TestLoad.load!(worktree), "commit.max_lines") == 3000
    end

    test "P-4: both policy files at the base tip are a precondition error" do
      root = TestRepo.new()
      TestRepo.commit!(root, "policy", %{
        ".vibeflow.json" => "{}",
        ".config/vibeflow.json" => "{}"
      })
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "master")
      worktree = TestRepo.worktree!(root, "feature/x")

      assert {:error, {:precondition, _message}} = TestLoad.load(worktree)
    end

    test "P-4: both policy files in the working tree are a precondition error" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "{}")
      TestRepo.write!(root, ".config/vibeflow.json", "{}")

      assert {:error, {:precondition, message}} = TestLoad.load(root)
      assert message =~ "keep only one"
    end

    test "the policy file in .config is read when it is the only one" do
      root = TestRepo.new()
      TestRepo.write!(root, ".config/vibeflow.json", JSON.encode!(%{"commit" => %{"max_lines" => 77}}))

      assert TestLoad.raw(TestLoad.load!(root), "commit.max_lines") == 77
    end

    test "a policy file named with the vf name is read at the root and in .config" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vf.json", JSON.encode!(%{"commit" => %{"max_lines" => 66}}))
      assert TestLoad.raw(TestLoad.load!(root), "commit.max_lines") == 66

      other = TestRepo.new()
      TestRepo.write!(other, ".config/vf.json", JSON.encode!(%{"commit" => %{"max_lines" => 55}}))
      assert TestLoad.raw(TestLoad.load!(other), "commit.max_lines") == 55
    end

    test "a vibeflow name and a vf name in one place are a precondition error" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "{}")
      TestRepo.write!(root, ".vf.json", "{}")

      assert {:error, {:precondition, message}} = TestLoad.load(root)
      assert message == "both .vibeflow.json and .vf.json exist; keep only one of them"
    end

    test "a vf-named policy file at the base tip is read, not the working copy" do
      root = TestRepo.new()
      TestRepo.commit!(root, "policy", %{".vf.json" => JSON.encode!(%{"commit" => %{"max_lines" => 44}})})
      TestRepo.branch!(root, "feature/x")
      TestRepo.set_config!(root, "gitflow.branch.feature/x.base", "master")
      worktree = TestRepo.worktree!(root, "feature/x")
      TestRepo.write!(worktree, ".vf.json", JSON.encode!(%{"commit" => %{"max_lines" => 999}}))

      assert TestLoad.raw(TestLoad.load!(worktree), "commit.max_lines") == 44
    end

    test "a user file named with the vf name is read when the vibeflow name is missing" do
      root = ns_repo()
      dir = TestRepo.tmp_path("vf_config_vf_user")
      on_exit(fn -> File.rm_rf!(dir) end)
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "vf.json"), JSON.encode!(%{"acme" => %{"commit" => %{"max_lines" => 33}}}))

      user = Path.join(dir, "vibeflow.json")
      assert TestLoad.raw(TestLoad.load!(root, %{}, user), "commit.max_lines") == 33
    end

    test "both user file names are a precondition error" do
      root = ns_repo()
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 1}}})
      File.write!(Path.join(Path.dirname(user), "vf.json"), "{}")

      assert {:error, {:precondition, message}} = TestLoad.load(root, %{}, user)
      assert message =~ "keep only one"
    end

    test "P-22: a repository that is not a git repository is a precondition error" do
      dir = TestRepo.tmp_path("vf_config_not_repo")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, {:precondition, _message}} = TestLoad.load(dir)
    end

    test "P-34: a missing user file and a missing .env are no error" do
      root = ns_repo()

      assert {:ok, loaded} = TestLoad.load(root, %{}, TestRepo.missing_user_file())
      assert loaded.warnings == []
    end

    test "a directory where the user file should be is unreadable" do
      root = ns_repo()
      dir = TestRepo.tmp_path("vf_config_dir_user")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      assert {:error, {:unreadable, ^dir}} = TestLoad.load(root, %{}, dir)
    end

    test "a directory named .env is unreadable" do
      root = ns_repo()
      File.mkdir_p!(Path.join(root, ".env"))

      assert {:error, {:unreadable, path}} = TestLoad.load(root)
      assert path == Path.join(root, ".env")
    end

    test "a malformed .env line is invalid and names the file and line" do
      root = ns_repo()
      TestRepo.write!(root, ".env", "GOOD=1\nnot a pair\n")

      assert {:error, {:invalid, path, message}} = TestLoad.load(root)
      assert path == Path.join(root, ".env")
      assert message == "line 2: expected KEY=VALUE"
    end

    test "env:KEY in a policy file takes the value from .env" do
      root = ns_repo("acme")
      repo_file(root, %{"commit" => %{"max_lines" => "env:MAX_LINES_FROM_ENV"}})
      TestRepo.write!(root, ".env", "MAX_LINES_FROM_ENV=500\n")

      loaded = TestLoad.load!(root)

      assert TestLoad.raw(loaded, "commit.max_lines") == 500
      assert loaded.policy.sources["commit.max_lines"] == :repo
    end

    test "P-27: env:KEY is unresolved when the variable is only in the process environment" do
      root = ns_repo("acme")
      repo_file(root, %{"commit" => %{"max_lines" => "env:ACME__COMMIT__MAX_LINES"}})

      loaded = TestLoad.load!(root, %{"ACME__COMMIT__MAX_LINES" => "900"})

      assert TestLoad.raw(loaded, "commit.max_lines") == 900
      assert loaded.policy.sources["commit.max_lines"] == :runtime
      assert Enum.any?(loaded.warnings, &(&1 =~ "env:ACME__COMMIT__MAX_LINES"))
    end

    test "a .env value that is invalid for its key is invalid" do
      root = ns_repo("acme")
      repo_file(root, %{"commit" => %{"max_lines" => "env:ACME__COMMIT__MAX_LINES"}})
      TestRepo.write!(root, ".env", "ACME__COMMIT__MAX_LINES=lots\n")

      assert {:error, {:invalid, "commit.max_lines", _reason}} = TestLoad.load(root)
    end

    test "a local git config value is typed like any other value" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.commit.max-lines", "lots")

      assert {:error, {:invalid, "commit.max_lines", _reason}} = TestLoad.load(root)
    end

    test "a local dynamic key is read from git config" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.git.backend.status", "cli")

      loaded = TestLoad.load!(root)

      assert loaded.policy.values["git.backend.status"] == {:str, "cli"}
      assert loaded.policy.sources["git.backend.status"] == :local
    end

    test "an unknown key in git config warns" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.bogus.key", "1")

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key bogus.key"))
    end

    test "a repository with no policy file and no git config loads without warnings" do
      root = TestRepo.new()

      assert {:ok, %{warnings: []}} = Loader.load(root, TestRepo.missing_user_file(), %{}, Vf.Git.Wrapper)
    end
  end

  describe "file contents" do
    test "P-35: an unknown key in the repository file warns and is ignored" do
      root = ns_repo()
      repo_file(root, %{"bogus" => %{"thing" => 1}})

      loaded = TestLoad.load!(root)

      assert Enum.any?(loaded.warnings, &(&1 =~ "unknown key bogus.thing"))
      refute Map.has_key?(loaded.policy.values, "bogus.thing")
    end

    test "P-37: a malformed JSON file names the file and its line and column" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "{\n  \"commit\": {\"max_lines\": }\n}")

      assert {:error, {:invalid, path, message}} = TestLoad.load(root)
      assert path == Path.join(root, ".vibeflow.json")
      assert message =~ "line 2"
      assert message =~ "column"
    end

    test "P-37: an invalid value names its key" do
      root = ns_repo()
      repo_file(root, %{"coverage" => %{"lines" => "high"}})

      assert {:error, {:invalid, "coverage.lines", reason}} = TestLoad.load(root)
      assert reason == "expected a number from 0 to 100"
    end

    test "a policy file whose top level is not an object is invalid" do
      root = TestRepo.new()
      TestRepo.write!(root, ".vibeflow.json", "[1, 2]")

      assert {:error, {:invalid, _path, "the top level must be a JSON object"}} = TestLoad.load(root)
    end

    test "the locked list must be a list of key names" do
      root = ns_repo()
      repo_file(root, %{"locked" => "commit.max_lines"})

      assert {:error, {:invalid, "locked", _reason}} = TestLoad.load(root)
    end

    test "a locked list of non-strings is invalid" do
      root = ns_repo()
      repo_file(root, %{"locked" => [1]})

      assert {:error, {:invalid, "locked", _reason}} = TestLoad.load(root)
    end

    test "a user object that is not an object is invalid" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{"acme" => "nope"})

      assert {:error, {:invalid, ^user, "the acme object must be a JSON object"}} =
               TestLoad.load(root, %{}, user)
    end

    test "a user file that is not valid JSON is invalid and names the file" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{})
      File.write!(user, "{")

      assert {:error, {:invalid, ^user, message}} = TestLoad.load(root, %{}, user)
      assert message =~ "invalid JSON"
    end

    test "P-24: a timeout of 0 is invalid" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{"message" => %{"timeout_secs" => 0}}})

      assert {:error, {:invalid, "commit.message.timeout_secs", _reason}} = TestLoad.load(root)
    end

    test "P-25: git.backend accepts only wrapper and cli" do
      root = ns_repo()
      repo_file(root, %{"git" => %{"backend" => "git2"}})

      assert {:error, {:invalid, "git.backend", _reason}} = TestLoad.load(root)
    end

    test "P-39: null for a key whose default is set is invalid" do
      root = ns_repo()
      repo_file(root, %{"coverage" => %{"lines" => nil}})

      assert {:error, {:invalid, "coverage.lines", "must not be null"}} = TestLoad.load(root)
    end

    test "P-39: null for an agent resolves to unset" do
      root = ns_repo()
      repo_file(root, %{})
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"message" => %{"agent" => nil}}}})

      loaded = TestLoad.load!(root, %{}, user)

      assert TestLoad.value(loaded, "commit.message.agent") == nil
      assert loaded.policy.sources["commit.message.agent"] == :user
    end

    test "P-40: a literal dotted key sets a per-command override" do
      root = ns_repo()
      repo_file(root, %{"git.backend.status" => "cli"})

      loaded = TestLoad.load!(root)

      assert loaded.policy.values["git.backend.status"] == {:str, "cli"}
      assert TestLoad.raw(loaded, "git.backend") == "wrapper"
    end

    test "P-40: a per-command key that is not a command name is unknown" do
      root = ns_repo()
      repo_file(root, %{"git.backend.Bad Name" => "cli"})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key git.backend.Bad Name"))
    end

    test "P-41: release.type takes npm, hex and forge, and null is unset" do
      for type <- ["npm", "hex", "forge"] do
        root = ns_repo()
        repo_file(root, %{"release" => %{"type" => type}})
        assert TestLoad.raw(TestLoad.load!(root), "release.type") == type
      end

      root = ns_repo()
      repo_file(root, %{"release" => %{"type" => nil}})
      assert TestLoad.value(TestLoad.load!(root), "release.type") == nil

      root = ns_repo()
      repo_file(root, %{"release" => %{"type" => "rubygems"}})
      assert {:error, {:invalid, "release.type", _reason}} = TestLoad.load(root)
    end

    test "P-42: forge.transport takes cli, api and wrapper" do
      for transport <- ["cli", "api", "wrapper"] do
        root = ns_repo()
        repo_file(root, %{"forge" => %{"transport" => transport}})
        assert TestLoad.raw(TestLoad.load!(root), "forge.transport") == transport
      end

      root = ns_repo()
      repo_file(root, %{"forge" => %{"transport" => "ssh"}})
      assert {:error, {:invalid, "forge.transport", _reason}} = TestLoad.load(root)
    end

    test "P-22: forge keys take their defaults, and the source of an override is recorded" do
      root = ns_repo("vf")
      repo_file(root, %{"forge" => %{"transport" => "api"}})

      loaded = TestLoad.load!(root, %{"VF__FORGE__TOKEN_ENV" => "MY_TOKEN"})

      assert TestLoad.value(loaded, "forge.flavour") == nil
      assert TestLoad.raw(loaded, "forge.transport") == "api"
      assert loaded.policy.sources["forge.transport"] == :repo
      assert TestLoad.raw(loaded, "forge.token_env") == "MY_TOKEN"
      assert loaded.policy.sources["forge.token_env"] == :runtime
    end

    test "P-22: an invalid forge.token_env is invalid" do
      root = ns_repo()
      repo_file(root, %{"forge" => %{"token_env" => "1BAD"}})

      assert {:error, {:invalid, "forge.token_env", _reason}} = TestLoad.load(root)
    end

    test "P-44: codeberg is not a forge flavour" do
      root = ns_repo()
      repo_file(root, %{"forge" => %{"flavour" => "codeberg"}})

      assert {:error, {:invalid, "forge.flavour", _reason}} = TestLoad.load(root)
    end

    test "P-45: codes is not an agent, and codex is" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{"message" => %{"agent" => "codes"}}})
      assert {:error, {:invalid, "commit.message.agent", _reason}} = TestLoad.load(root)

      root = ns_repo()
      TestRepo.set_config!(root, "vf.commit.message.agent", "codex")
      assert TestLoad.raw(TestLoad.load!(root), "commit.message.agent") == "codex"
    end

    test "an empty local value is unset for a nullable key" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.commit.message.agent", "")

      assert TestLoad.value(TestLoad.load!(root), "commit.message.agent") == nil
    end

    test "a non-nullable key given an empty text is typed as text" do
      root = ns_repo()
      TestRepo.set_config!(root, "vf.just.check-recipe", "")

      assert TestLoad.raw(TestLoad.load!(root), "just.check_recipe") == ""
    end
  end

  describe "flow" do
    test "P-47: branched_from takes only the long-running branches" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"topic" => %{"feature" => %{"branched_from" => "other"}}}})

      assert {:error, {:invalid, "flow.topic.feature.branched_from", _reason}} = TestLoad.load(root)
    end

    test "P-48: a merge strategy is invalid" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"topic" => %{"feature" => %{"upstream_strategy" => "merge"}}}})

      assert {:error, {:invalid, "flow.topic.feature.upstream_strategy", _reason}} = TestLoad.load(root)
    end

    test "P-49: a format that is not a regular expression is invalid at load" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"topic" => %{"feature" => %{"format" => "["}}}})

      assert {:error, {:invalid, "flow.topic.feature.format", _reason}} = TestLoad.load(root)
    end

    test "P-50: a new topic type takes the topic defaults for every other field" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"topic" => %{"hotfix" => %{"prefix" => "hotfix"}}}})

      loaded = TestLoad.load!(root)

      assert TestLoad.raw(loaded, "flow.topic.hotfix.prefix") == "hotfix"
      assert TestLoad.raw(loaded, "flow.topic.hotfix.branched_from") == "dev"
      assert TestLoad.raw(loaded, "flow.topic.hotfix.integrate_into") == "dev"
      assert TestLoad.raw(loaded, "flow.topic.hotfix.default_version_bump") == "patch"
      assert TestLoad.raw(loaded, "flow.topic.hotfix.worktree") == true
      assert TestLoad.raw(loaded, "flow.topic.hotfix.tag") == false
      assert TestLoad.raw(loaded, "flow.topic.hotfix.format") =~ "^[a-z]"
    end

    test "P-51: a new base branch with no fields takes the base defaults" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"base" => %{"ops" => %{}}}})

      loaded = TestLoad.load!(root)

      assert TestLoad.raw(loaded, "flow.base.ops.branched_from") == "master"
      assert TestLoad.raw(loaded, "flow.base.ops.integrate_into") == "master"
      assert TestLoad.raw(loaded, "flow.base.ops.upstream_strategy") == "ff"
      assert TestLoad.raw(loaded, "flow.base.ops.downstream_strategy") == "rebase"
      assert TestLoad.raw(loaded, "flow.base.ops.tag") == true
      assert TestLoad.raw(loaded, "flow.base.ops.worktree") == false
      refute Map.has_key?(loaded.policy.values, "flow.base.ops.prefix")
    end

    test "a flow branch declared with a runtime variable takes its class defaults" do
      root = ns_repo("acme")

      loaded = TestLoad.load!(root, %{"ACME__FLOW__TOPIC__HOTFIX__PREFIX" => "hf"})

      assert TestLoad.raw(loaded, "flow.topic.hotfix.prefix") == "hf"
      assert TestLoad.raw(loaded, "flow.topic.hotfix.worktree") == true
      assert loaded.policy.sources["flow.topic.hotfix.prefix"] == :runtime
      assert loaded.policy.sources["flow.topic.hotfix.worktree"] == :default
    end

    test "a flow field of a class that does not have it is unknown" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"base" => %{"dev" => %{"prefix" => "dev"}}}})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key flow.base.dev.prefix"))
    end

    test "the root class holds only master" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"root" => %{"trunk" => %{"tag" => true}}}})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key flow.root.trunk.tag"))
    end

    test "a flow key whose class is unknown is unknown" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"other" => %{"x" => %{"tag" => true}}}})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key flow.other.x.tag"))
    end

    test "a flow key with an empty branch name is unknown" do
      root = ns_repo()
      repo_file(root, %{"flow.topic..prefix" => "x"})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key flow.topic..prefix"))
    end

    test "a flow key that is only a class is unknown" do
      root = ns_repo()
      repo_file(root, %{"flow" => %{"topic" => "x"}})

      assert Enum.any?(TestLoad.load!(root).warnings, &(&1 =~ "unknown key flow.topic"))
    end

    test "an empty object that is not a flow branch is dropped without a warning" do
      root = ns_repo()
      repo_file(root, %{"commit" => %{}, "flow" => %{}})

      assert TestLoad.load!(root).warnings == []
    end
  end

  describe "unknown keys by layer" do
    test "an unknown namespaced runtime variable is not policy and does not warn" do
      root = ns_repo("acme")

      loaded = TestLoad.load!(root, %{"ACME__NO__SUCH__KEY" => "1"})

      assert loaded.warnings == []
      refute Map.has_key?(loaded.policy.values, "no.such.key")
    end

    test "an unknown namespaced .env variable is not policy and does not warn" do
      root = ns_repo("acme")
      TestRepo.write!(root, ".env", "ACME__NO__SUCH__KEY=1\n")

      assert TestLoad.load!(root).warnings == []
    end

    test "an unknown key in the user file warns and names the user policy file" do
      root = ns_repo("acme")
      user = TestRepo.user_file!(%{"acme" => %{"bogus" => 1}})

      loaded = TestLoad.load!(root, %{}, user)

      assert loaded.warnings == ["unknown key bogus in the user policy file is ignored"]
    end

    test "a forge.transport.publish or forge.transport.integrate key is refused in every layer" do
      for name <- ["publish", "integrate"] do
        key = "forge.transport.#{name}"
        refused = {:error, {:invalid, key, "unknown key: vf publish and vf integrate always use the api transport"}}
        var = "ACME__FORGE__TRANSPORT__#{String.upcase(name)}"

        git = ns_repo("acme")
        TestRepo.set_config!(git, "vf.#{key}", "api")
        assert TestLoad.load(git) == refused

        assert TestLoad.load(repo_file(ns_repo("acme"), %{key => "api"})) == refused
        assert TestLoad.load(ns_repo("acme"), %{var => "api"}) == refused

        dotenv = ns_repo("acme")
        TestRepo.write!(dotenv, ".env", "#{var}=api\n")
        assert TestLoad.load(dotenv) == refused

        user = TestRepo.user_file!(%{"acme" => %{key => "api"}})
        assert TestLoad.load(ns_repo("acme"), %{}, user) == refused
      end
    end
  end

  describe "sinks in the user file" do
    test "sinks are not read as policy and do not warn" do
      root = ns_repo("acme")

      user =
        TestRepo.user_file!(%{
          "acme" => %{"sinks" => [%{"name" => "local", "kind" => "otlp"}]}
        })

      assert TestLoad.load!(root, %{}, user).warnings == []
    end
  end

  describe "load outside a repository" do
    test "P-16: no repository gives the defaults and no message about --user" do
      user = TestRepo.user_file!(%{"acme" => %{"commit" => %{"max_lines" => 1}}})

      assert {:ok, loaded} = TestLoad.load(nil, %{"ACME__COMMIT__MAX_LINES" => "1"}, user)

      assert loaded.warnings == []
      assert TestLoad.raw(loaded, "commit.max_lines") == 3000
      assert loaded.policy.sources["commit.max_lines"] == :default
    end
  end
end
