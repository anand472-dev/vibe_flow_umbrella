defmodule Vf.CLI.DoctorTest do
  use ExUnit.Case, async: true

  import Vf.CLI.TestSupport

  alias Vf.CLI.Doctor

  @usage "usage: vf doctor\n"

  defp lines(report), do: String.split(report, "\n", trim: true)

  # A repository with a namespace, so the user file is read (vf_config §8).
  defp namespaced_repo do
    root = repo()
    set_config!(root, "vf.namespace", "acme")
    root
  end

  defp run(cwd, env, opts \\ []), do: Doctor.run(cwd, env, opts)

  describe "the command line" do
    test "no argument is accepted" do
      env = env(bin(%{"git" => :git}))

      assert {0, _report, ""} = Doctor.main([], tmp("outside"), env)
    end

    test "--probe is a usage error, like any other argument" do
      env = env(bin(%{"git" => :git}))

      assert Doctor.main(["--probe"], tmp("outside"), env) == {2, "", @usage}
    end

    test "any other argument is a usage error with exit 2, and nothing on stdout" do
      env = env(bin(%{"git" => :git}))

      assert Doctor.main(["--force"], tmp("outside"), env) == {2, "", @usage}
      assert Doctor.main(["--probe", "more"], tmp("outside"), env) == {2, "", @usage}
    end
  end

  describe "git (§5.1, §4)" do
    test "a git that is not on PATH exits 127 with one FAIL line" do
      assert {127, report} = run(tmp("outside"), env(tmp("empty")))

      assert lines(report) == ["FAIL git is not on PATH; install git 2.54 or later"]
    end

    test "an old git is a FAIL and exits 1" do
      env = env(bin(%{"git" => "git version 2.30.0"}))

      assert {1, report} = run(tmp("outside"), env)
      assert report =~ "FAIL git 2.30.0 is older than the minimum 2.54"
    end

    test "a git whose version cannot be read is a FAIL" do
      env = env(bin(%{"git" => "something else"}))

      assert {1, report} = run(tmp("outside"), env)
      assert report =~ "FAIL git: could not read the version from"
    end

    test "the real git passes" do
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(tmp("outside"), env)
      assert report =~ ~r/^PASS git \d+\.\d+/m
    end
  end

  describe "repository and policy (§5.2, §5.3)" do
    test "outside a repository is a WARN, and the policy still loads with the defaults" do
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(tmp("outside"), env)
      assert report =~ "WARN not inside a git repository; the repository policy is not read"
      assert report =~ ~r/^PASS policy sha256:/m
    end

    test "inside a repository with a namespace passes" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(root, env)
      assert report =~ "PASS repository #{root}"
      refute report =~ "has no namespace"
    end

    test "a repository with no namespace is a WARN, not a FAIL" do
      root = repo()
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(root, env)
      assert report =~ "WARN repository has no namespace; the user file and runtime variables are not read"
    end

    test "a .git that git cannot read is a FAIL, and the policy is not checked" do
      dir = tmp("broken")
      File.mkdir_p!(Path.join(dir, ".git"))
      env = env(bin(%{"git" => :git}))

      assert {1, report} = run(dir, env)
      assert report =~ "FAIL cannot read the git repository at #{dir}; its policy is not checked"
      refute report =~ "policy sha256"
    end

    test "a policy warning is a WARN line" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      write!(root, ".vibeflow.json", JSON.encode!(%{"bogus" => 1}))
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(root, env)
      assert report =~ "WARN policy: unknown key bogus in the repository policy file is ignored"
    end

    test "both policy files in a repository are a policy FAIL with exit 1" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      write!(root, ".vibeflow.json", "{}")
      write!(root, ".config/vibeflow.json", "{}")
      env = env(bin(%{"git" => :git}))

      assert {1, report} = run(root, env)
      assert report =~ "FAIL policy: both .vibeflow.json and .config/vibeflow.json exist; keep only one of them"
      refute report =~ "policy sha256"
    end

    test "a vibeflow name and a vf name in one repository are a policy FAIL with exit 1" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      write!(root, ".vibeflow.json", "{}")
      write!(root, ".vf.json", "{}")
      env = env(bin(%{"git" => :git}))

      assert {1, report} = run(root, env)
      assert report =~ "FAIL policy: both .vibeflow.json and .vf.json exist; keep only one of them"
      refute report =~ "policy sha256"
    end

    test "a repository policy file named with the vf name is read" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      write!(root, ".config/vf.json", JSON.encode!(%{"bogus" => 1}))
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(root, env)
      assert report =~ "WARN policy: unknown key bogus in the repository policy file is ignored"
    end

    test "a vibeflow name and a vf name in the user file directory are a policy FAIL" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      env = env(bin(%{"git" => :git}), %{"acme" => %{}})
      vf = Path.join(env["XDG_CONFIG_HOME"], "vf.json")
      File.write!(vf, "{}")

      assert {1, report} = run(root, env)
      assert report =~ "FAIL policy: both #{user_file(env)} and #{vf} exist; keep only one of them"
    end

    test "an invalid value in the user file is a policy FAIL that names the key" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      env = env(bin(%{"git" => :git}), %{"acme" => %{"commit" => %{"max_lines" => "lots"}}})

      assert {1, report} = run(root, env)
      assert report =~ "FAIL policy: commit.max_lines: expected a whole number"
    end

    test "a user file that cannot be read is a policy FAIL" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      env = env(bin(%{"git" => :git}))
      File.mkdir_p!(user_file(env))

      assert {1, report} = run(root, env)
      assert report =~ "FAIL policy: cannot read #{user_file(env)}"
    end

    test "a policy that does not load still runs the tool and repository checks" do
      root = namespaced_repo()
      env = env(bin(%{"git" => :git}), %{"acme" => %{"commit" => %{"max_lines" => "lots"}}})

      assert {1, report} = run(root, env)
      assert report =~ ~r/^PASS git /m
      assert report =~ ~r/^PASS repository /m
      assert report =~ "FAIL policy: commit.max_lines: expected a whole number"
      refute report =~ "policy sha256"
    end

    test "a policy that does not load says that the just, agent and forge checks could not run" do
      root = namespaced_repo()
      env = env(bin(%{"git" => :git}), %{"acme" => %{"commit" => %{"max_lines" => "lots"}}})

      assert {1, report} = run(root, env)

      assert report =~
               "WARN the just check could not run, because the policy did not load"

      assert report =~
               "WARN the commit-message agent check could not run, because the policy did not load"

      assert report =~ "WARN the forge checks could not run, because the policy did not load"
    end
  end

  describe "just (§5.1)" do
    test "a required just that is not on PATH exits 127" do
      root = repo()
      write!(root, "justfile", "build:\n")
      env = env(bin(%{"git" => :git}))

      assert {127, report} = run(root, env)
      assert report =~ "FAIL just is not on PATH; install just 1.58 or later"
    end

    test "a justfile at the root makes just required, and a current just passes" do
      root = repo()
      write!(root, "justfile", "build:\n")
      env = env(bin(%{"git" => :git, "just" => "just 1.59.0"}))

      assert {0, report} = run(root, env)
      assert report =~ "PASS just 1.59.0 (minimum 1.58)"
    end

    test "a recipe named in the policy makes just required" do
      root = repo()
      set_config!(root, "vf.namespace", "acme")
      env = env(bin(%{"git" => :git}), %{"acme" => %{"just" => %{"check_recipe" => "check"}}})

      assert {127, report} = run(root, env)
      assert report =~ "FAIL just is not on PATH"
    end

    test "an old just is a FAIL with exit 1" do
      root = repo()
      write!(root, "justfile", "build:\n")
      env = env(bin(%{"git" => :git, "just" => "just 1.40.0"}))

      assert {1, report} = run(root, env)
      assert report =~ "FAIL just 1.40.0 is older than the minimum 1.58"
    end

    test "a just whose version cannot be read is a WARN" do
      root = repo()
      write!(root, "justfile", "build:\n")
      env = env(bin(%{"git" => :git, "just" => "no version here"}))

      assert {0, report} = run(root, env)
      assert report =~ "WARN just: could not read the version from"
    end

    test "when just is not required, no just line is printed" do
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(tmp("outside"), env)
      refute report =~ "just"
    end
  end

  describe "the commit-message agent (§5.1)" do
    test "a stub agent is a WARN, and its PATH is not checked" do
      env = env(bin(%{"git" => :git}), %{"acme" => %{"commit" => %{"message" => %{"agent" => "claude"}}}})

      assert {0, report} = run(namespaced_repo(), env)
      assert report =~ "WARN commit-message agent claude is not built in this build; not checked"
    end

    test "an agent with no adapter is a WARN" do
      env = env(bin(%{"git" => :git}), %{"acme" => %{"commit" => %{"message" => %{"agent" => "copilot"}}}})

      assert {0, report} = run(namespaced_repo(), env)
      assert report =~ "WARN commit-message agent copilot has no adapter in this build; not checked"
    end

    test "an agent with an adapter passes when its program is on PATH, and fails when it is not" do
      user = %{"acme" => %{"commit" => %{"message" => %{"agent" => "claude"}}}}
      agents = %{"claude" => Vf.CLI.FakeAgent}

      assert {0, report} = run(namespaced_repo(), env(bin(%{"git" => :git, "fakeagent" => "x"}), user), agents: agents)
      assert report =~ "PASS commit-message agent claude"

      assert {1, report} = run(namespaced_repo(), env(bin(%{"git" => :git}), user), agents: agents)
      assert report =~ "FAIL commit-message agent claude is not on PATH; install the claude CLI"
    end

    test "with no agent set, no agent line is printed" do
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(namespaced_repo(), env)
      refute report =~ "commit-message agent"
    end
  end

  describe "delivery (§5.4)" do
    test "the backlog and the delivery daemon are WARN lines, since neither is built" do
      env = env(bin(%{"git" => :git}))

      assert {0, report} = run(tmp("outside"), env)
      assert report =~ "WARN delivery backlog: not built in this build"
      assert report =~ "WARN delivery daemon: not built in this build"
    end

    test "an otlp sink passes, and an unsupported sink kind is a WARN" do
      user = %{
        "acme" => %{
          "sinks" => [%{"name" => "local", "kind" => "otlp"}, %{"name" => "odd", "kind" => "pigeon"}]
        }
      }

      assert {0, report} = run(tmp("outside"), env(bin(%{"git" => :git}), user))
      assert report =~ "PASS sink acme.local (otlp)"
      assert report =~ "WARN sink: sink acme.odd has unsupported kind pigeon; it is ignored"
    end

    test "a transporter sink whose command is on PATH passes, and the live transporter is a WARN" do
      user = %{"acme" => %{"sinks" => [%{"name" => "waka", "kind" => "transporter", "command" => ["waka-send", "--batch"]}]}}
      env = env(bin(%{"git" => :git, "waka-send" => "x"}), user)

      assert {0, report} = run(tmp("outside"), env)
      assert report =~ "PASS sink acme.waka (transporter)"
      assert report =~ "WARN transporter sink acme.waka: the live transporter is not built in this build"
    end

    test "a transporter sink whose command is not on PATH is a FAIL" do
      user = %{"acme" => %{"sinks" => [%{"name" => "waka", "kind" => "transporter", "command" => ["waka-send"]}]}}

      assert {1, report} = run(tmp("outside"), env(bin(%{"git" => :git}), user))
      assert report =~ "FAIL transporter sink acme.waka: command waka-send is not on PATH"
    end

    test "a transporter sink with no command is a sinks FAIL that names the sink" do
      user = %{"acme" => %{"sinks" => [%{"name" => "waka", "kind" => "transporter"}]}}

      assert {1, report} = run(tmp("outside"), env(bin(%{"git" => :git}), user))
      assert report =~ "FAIL sinks: acme.waka: a transporter sink needs a command"
    end
  end

  test "a run prints one PASS, WARN or FAIL line per check, and nothing else" do
    root = repo()
    set_config!(root, "vf.namespace", "acme")

    assert {0, report} = run(root, env(bin(%{"git" => :git})))

    for line <- lines(report), do: assert(line =~ ~r/^(PASS|WARN|FAIL) \S/, line)
  end
end
