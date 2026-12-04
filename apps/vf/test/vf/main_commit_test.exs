defmodule Vf.MainCommitTest do
  # async: false, because capture_io(:stderr) swaps the standard error device for the whole VM.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Vf.Config
  alias Vf.Main
  alias Vf.TestRepo
  alias Vf.TestRepo.Tmp

  # A repository of its own, a directory for the `just` binary, and a state directory. A commit records
  # its event, so the state directory is written: the tests check that it is.
  setup do
    scratch = Tmp.dir("vf_main_commit_")
    File.mkdir_p!(scratch)
    on_exit(fn -> File.rm_rf!(scratch) end)

    repo = TestRepo.copy(Path.join(scratch, "repo"))
    bin = Path.join(scratch, "bin")
    state = Path.join(scratch, "state")

    env = %{
      "PATH" => bin <> ":" <> System.get_env("PATH", ""),
      "VF_STATE_DIR" => state,
      "XDG_CONFIG_HOME" => Path.join(scratch, "config")
    }

    File.write!(Path.join(repo, "justfile"), "vf-check:\n    true\n")
    stage!(repo, "lib/a.ex", "x\n")

    %{repo: repo, bin: bin, state: state, env: env, scratch: scratch}
  end

  # A `just` that lists the gate's recipes, and runs each with the exit code given.
  defp fake_just(bin, check_exit, test_exit) do
    File.mkdir_p!(bin)
    path = Path.join(bin, "just")

    File.write!(path, """
    #!/bin/sh
    if [ "$1" = "--dump" ]; then
      printf '%s' '{"recipes":{"vf-check":{},"vf-test":{}}}'
      exit 0
    fi
    case "$1" in
      vf-check) echo "checking"; exit #{check_exit} ;;
      vf-test) echo "testing"; exit #{test_exit} ;;
    esac
    """)

    File.chmod!(path, 0o755)
  end

  defp stage!(repo, path, content) do
    full = Path.join(repo, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, content)
    TestRepo.git!(repo, ["add", path])
  end

  defp head(repo), do: TestRepo.git!(repo, ["rev-parse", "HEAD"])

  defp vf(argv, cwd, env) do
    test = self()

    stderr =
      capture_io(:stderr, fn ->
        stdout = capture_io(fn -> send(test, {:code, Main.run(argv, cwd, env)}) end)
        send(test, {:stdout, stdout})
      end)

    assert_received {:code, code}
    assert_received {:stdout, stdout}
    %{code: code, out: stdout, err: stderr}
  end

  # A user config with the namespace `acme` in the repository, so the policy reads `block` from the user layer.
  defp user_config(repo, env, block) do
    TestRepo.git!(repo, ["config", "--local", "vf.namespace", "acme"])
    path = Config.user_file(env)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, JSON.encode!(%{"acme" => block}))
  end

  describe "vf commit" do
    test "-m commits the staged changes with the message, records the attestation, and exits 0",
         %{
           repo: repo,
           bin: bin,
           state: state,
           env: env
         } do
      fake_just(bin, 0, 0)
      before = head(repo)

      assert %{code: 0, out: out, err: ""} = vf(["commit", "-m", "feat: add x"], repo, env)
      assert out =~ ~r/PASS test: vf-test\n\[main [0-9a-f]{7}\] feat: add x\n\z/
      assert TestRepo.git!(repo, ["log", "-1", "--format=%s"]) == "feat: add x"
      refute head(repo) == before
      assert TestRepo.git!(repo, ["for-each-ref", "refs/notes/"]) != ""
      assert File.exists?(state)
    end

    test "a bad argument is a usage error, exit 2, and nothing runs", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0, 0)
      before = head(repo)

      assert %{code: 2, out: "", err: "vf commit: usage: vf commit [-m MESSAGE] [-y|--yes]\n"} =
               vf(["commit", "--amend"], repo, env)

      assert head(repo) == before
    end

    test "with nothing staged, exit 2, and nothing runs", %{repo: repo, bin: bin, env: env} do
      fake_just(bin, 0, 0)
      TestRepo.git!(repo, ["reset", "-q", "--", "lib/a.ex"])

      assert %{code: 2, out: "", err: "vf commit: nothing staged\n"} =
               vf(["commit", "-m", "x"], repo, env)
    end

    test "a blocked gate exits 1, and no commit is made", %{repo: repo, bin: bin, env: env} do
      fake_just(bin, 1, 0)
      before = head(repo)

      assert %{code: 1, out: out, err: ""} = vf(["commit", "-m", "feat: add x"], repo, env)
      assert out =~ "FAIL check: vf-check exited 1"
      assert out =~ "SKIP test: the check failed"
      assert head(repo) == before
    end

    test "a repository with no justfile cannot pass the gate, so it is a usage error", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0, 0)
      File.rm!(Path.join(repo, "justfile"))
      before = head(repo)

      assert %{code: 2, out: "", err: "vf commit: no justfile in the repository\n"} =
               vf(["commit", "-m", "x"], repo, env)

      assert head(repo) == before
    end

    test "a just that is not on the PATH exits 127, and no commit is made", %{
      repo: repo,
      scratch: scratch,
      state: state
    } do
      # The PATH keeps git and nothing else, so no just is found. The state directory is set, because a
      # commit opens the spool before its gate runs.
      bin = Path.join(scratch, "git-only")
      File.mkdir_p!(bin)
      File.ln_s!(System.find_executable("git"), Path.join(bin, "git"))

      env = %{
        "PATH" => bin,
        "VF_STATE_DIR" => state,
        "XDG_CONFIG_HOME" => Path.join(scratch, "config")
      }

      before = head(repo)

      assert %{code: 127, out: "", err: "vf commit: just is not on PATH; install just\n"} =
               vf(["commit", "-m", "x"], repo, env)

      assert head(repo) == before
    end

    test "without -m and without an agent there is no message, exit 2", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0, 0)

      assert %{code: 2, err: err} = vf(["commit"], repo, env)
      assert err == "vf commit: no message: pass -m or set commit.message.agent\n"
    end

    test "an agent set in the user config is called, and its refusal exits 2, with nothing committed",
         %{
           repo: repo,
           bin: bin,
           env: env
         } do
      fake_just(bin, 0, 0)

      user_config(repo, env, %{
        "commit" => %{"message" => %{"agent" => "claude", "assume_consent" => true}}
      })

      before = head(repo)

      assert %{code: 2, out: "", err: err} = vf(["commit"], repo, env)
      assert err == "vf commit: agent claude: the claude agent is not built in this build\n"
      assert head(repo) == before
    end

    test "an agent with no adapter in this build is refused when a message is needed", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0, 0)
      user_config(repo, env, %{"commit" => %{"message" => %{"agent" => "copilot"}}})

      assert %{
               code: 2,
               err: "vf commit: commit-message agent copilot has no adapter in this build\n"
             } =
               vf(["commit"], repo, env)

      assert %{code: 0} = vf(["commit", "-m", "by hand"], repo, env)
    end

    test "-h and --help print the usage, exit 0, and run nothing", %{
      repo: repo,
      bin: bin,
      env: env
    } do
      fake_just(bin, 0, 0)
      before = head(repo)
      usage = "usage: vf commit [-m MESSAGE] [-y|--yes]\n"

      assert {0, out, ""} = Main.run(["commit", "-h"], repo, env)
      assert out =~ usage
      assert {0, ^out, ""} = Main.run(["commit", "--help"], repo, env)
      assert head(repo) == before
    end

    test "commit is not a stub: its help line does not say not built yet", %{repo: repo, env: env} do
      {0, out, ""} = Main.run(["help"], repo, env)

      assert Enum.any?(
               String.split(out, "\n"),
               &(String.starts_with?(&1, "  commit ") and
                   not String.ends_with?(&1, "(not built yet)"))
             )
    end
  end
end
