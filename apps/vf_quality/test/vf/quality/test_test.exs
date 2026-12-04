defmodule Vf.Quality.TestTest do
  use ExUnit.Case, async: true

  alias Vf.Config.Policy
  alias Vf.Pipeline.Cx
  alias Vf.Quality.{FakeJust, Test}
  alias Vf.TestRepo.Tmp

  @dump ["--dump", "--dump-format", "json"]

  defp policy(check \\ "vf-check", test \\ "vf-test") do
    %Policy{values: %{"just.check_recipe" => {:str, check}, "just.test_recipe" => {:str, test}}}
  end

  defp cx(env \\ %{}) do
    %Cx{event_id: "event", repo: %{root: nil}, policy: policy(), env: env, cwd: nil, argv: ["test"]}
  end

  # A repository directory with a justfile. The runner answers the recipes, so the file is only there
  # to be found.
  defp repo do
    root = Tmp.dir("vf_quality_repo_")
    File.mkdir_p!(root)
    File.write!(Path.join(root, "justfile"), "vf-check:\n    true\n")
    root
  end

  # A runner that answers the dump with `names`, and each recipe with its entry in `results`. Each call
  # is sent to the test process, so a test can see which recipes ran.
  defp runner(names, results) do
    test = self()
    dump = JSON.encode!(%{"recipes" => Map.new(names, &{&1, %{}})})

    fn _binary, args, opts ->
      send(test, {:ran, args, opts})
      if args == @dump, do: {:ok, {dump, 0}}, else: Map.fetch!(results, hd(args))
    end
  end

  defp out(cx), do: IO.iodata_to_binary(cx.output)

  describe "the action" do
    test "is named test, needs the repository, and is read-only, so it records nothing" do
      assert Test.name() == "test"
      assert Test.needs() == :repo
      assert Test.mutation() == nil
    end

    test "accepts exactly vf test, and refuses any argument with the usage" do
      assert {:ok, %Cx{}} = Test.preflight(%{cx() | argv: ["test"]})

      for argv <- [["test", "--check"], ["test", "extra"]] do
        assert Test.preflight(%{cx() | argv: argv}) == {:error, {:usage, "usage: vf test"}}
      end
    end
  end

  describe "run/4" do
    test "runs the check and the test recipe, prints each step, and passes" do
      results = %{
        "vf-check" => {:ok, {"checked\n", 0}},
        "vf-test" => {:ok, {"tested\n", 0}}
      }

      assert {:ok, :pass, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert out(cx) == "checked\nPASS check: vf-check\ntested\nPASS test: vf-test\n"
    end

    test "TR-4: a test recipe that exits 1 is a failed step, not an error" do
      results = %{
        "vf-check" => {:ok, {"", 0}},
        "vf-test" => {:ok, {"boom\n", 1}}
      }

      assert {:ok, {:blocked, "test-failed"}, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert out(cx) == "PASS check: vf-check\nboom\nFAIL test: vf-test exited 1\n"
    end

    test "TR-8: a check recipe that is not in the justfile is skipped, and the test recipe still runs" do
      results = %{"vf-test" => {:ok, {"tested\n", 0}}}

      assert {:ok, :pass, cx} = Test.run(cx(), repo(), "just", runner(["vf-test"], results))

      assert out(cx) == "SKIP check: vf-check is not in the justfile\ntested\nPASS test: vf-test\n"
      refute_received {:ran, ["vf-check"], _}
    end

    test "TR-9: a check that fails stops the run, so the test recipe does not run" do
      results = %{"vf-check" => {:ok, {"checked\n", 1}}, "vf-test" => {:ok, {"", 0}}}

      assert {:ok, {:blocked, "check-failed"}, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert out(cx) ==
               "checked\nFAIL check: vf-check exited 1\n" <>
                 "SKIP test: the check failed, so the test recipe does not run\n"

      refute_received {:ran, ["vf-test"], _}
    end

    test "a test recipe that is not in the justfile fails its step, and nothing runs" do
      results = %{"vf-check" => {:ok, {"", 0}}}

      assert {:ok, {:blocked, "no-test-recipe"}, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check"], results))

      assert out(cx) == "PASS check: vf-check\nFAIL test: vf-test is not in the justfile\n"
      refute_received {:ran, ["vf-test"], _}
    end

    test "NFR-C08-2: the recipes are discovered once per run" do
      results = %{"vf-check" => {:ok, {"", 0}}, "vf-test" => {:ok, {"", 0}}}

      assert {:ok, :pass, _cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert_received {:ran, @dump, _}
      refute_received {:ran, @dump, _}
    end

    test "a recipe that cannot run is a failed step, with the reason" do
      results = %{"vf-check" => {:ok, {"", 0}}, "vf-test" => {:error, :timeout}}

      assert {:ok, {:blocked, "test-failed"}, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert out(cx) == "PASS check: vf-check\nFAIL test: vf-test could not run: :timeout\n"
    end

    test "a justfile that cannot be read is a usage error, and no recipe runs" do
      failing = fn _binary, _args, _opts -> {:ok, {"error: no justfile\n", 1}} end

      assert Test.run(cx(), repo(), "just", failing) ==
               {:error, {:usage, "just --dump exited 1: error: no justfile"}}
    end

    test "a recipe output that does not end in a newline gets one before its verdict" do
      results = %{"vf-check" => {:ok, {"no newline", 0}}, "vf-test" => {:ok, {"", 0}}}

      assert {:ok, :pass, cx} =
               Test.run(cx(), repo(), "just", runner(["vf-check", "vf-test"], results))

      assert out(cx) == "no newline\nPASS check: vf-check\nPASS test: vf-test\n"
    end
  end

  describe "act/1" do
    test "exits with a missing tool when just is not on the PATH of the environment" do
      cx = %{cx(%{"PATH" => ""}) | repo: %{root: repo()}}

      assert Test.act(cx) == {:error, {:missing_tool, "just is not on PATH; install just"}}
    end

    test "runs the recipes of the justfile through Vf.Exec, with the context in their environment" do
      bin = Path.join(Tmp.dir("vf_quality_bin_"), "bin")
      FakeJust.write!(bin, %{"vf-check" => 0, "vf-test" => 1})
      cx = %{cx(%{"PATH" => bin}) | repo: %{root: repo()}}

      assert {:ok, {:blocked, "test-failed"}, cx} = Test.act(cx)

      assert out(cx) ==
               "ran vf-check in test\nPASS check: vf-check\n" <>
                 "ran vf-test in test\nFAIL test: vf-test exited 1\n"
    end
  end
end
