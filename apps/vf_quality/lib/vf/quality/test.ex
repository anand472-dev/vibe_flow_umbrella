defmodule Vf.Quality.Test do
  @moduledoc """
  `vf test` as a pipeline action (`Vf.Pipeline.Action`). It runs the check recipe, then the test
  recipe, from the justfile of the repository (C08, the Full suite). Each step prints its recipe's
  output, then one `PASS`, `FAIL` or `SKIP` line.

    * `check` is `just.check_recipe` (default `vf-check`). A check that is not in the justfile is
      skipped. A check that fails stops the run, so the test recipe does not run (TR-9).
    * `test` is `just.test_recipe` (default `vf-test`). A test recipe that is not in the justfile is a
      failed step with the rule `no-test-recipe`, because nothing would be tested.

  A recipe's exit code alone decides its step, and a non-zero exit is a failed step, never an error of
  vf (I1, TR-4). The run exits 0 when every step passes or is skipped, and 1 when a step fails. A
  repository with no justfile, or a `just --dump` that fails, is a usage error (exit 2). A `just` that is
  not on the PATH exits 127.

  The action is read-only (its mutation is nil), so it records nothing: its output is its result. The
  recipes run through `Vf.Exec` with `VF_CONTEXT=test` and `VF_WORKTREE` set. `act/1` runs them with
  `Vf.Exec.run/3`. `run/4` takes the runner, so a test can fake a step.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Pipeline.Action
  alias Vf.Pipeline.Cx
  alias Vf.Quality.Recipes

  # Vf.Exec has no infinite timeout, and a test run can take a long time. One day is longer than any run.
  @recipe_timeout 86_400_000

  @impl true
  def name, do: "test"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: ["test"]} = cx), do: {:ok, cx}
  def preflight(_cx), do: {:error, {:usage, "usage: vf test"}}

  @impl true
  def act(%Cx{repo: %{root: root}, env: env} = cx) do
    case Recipes.find_just(env) do
      nil -> {:error, {:missing_tool, "just is not on PATH; install just"}}
      just -> run(cx, root, just, &Vf.Exec.run/3)
    end
  end

  @doc """
  Runs the check and test steps of the repository at `root`, with the `just` binary `just` and the
  runner `runner`. The recipes are discovered once. The result is the outcome and the context that
  `act/1` returns, or the usage error when the justfile cannot be read.
  """
  @spec run(Cx.t(), Path.t(), Path.t(), Recipes.runner()) ::
          {:ok, Action.act_outcome(), Cx.t()} | {:error, Action.error()}
  def run(%Cx{} = cx, root, just, runner) do
    case Recipes.discover(root, just, runner) do
      {:ok, recipes} -> gates(cx, %{root: root, just: just, recipes: recipes, runner: runner})
      {:error, message} -> {:error, {:usage, message}}
    end
  end

  defp gates(cx, ctx) do
    case check(cx, ctx) do
      {:ok, cx} ->
        test(cx, ctx)

      {:failed, cx} ->
        cx = Cx.say(cx, "SKIP test: the check failed, so the test recipe does not run\n")
        {:ok, {:blocked, "check-failed"}, cx}
    end
  end

  defp check(cx, ctx) do
    {:str, name} = Config.value(cx.policy, "just.check_recipe")

    if name in ctx.recipes do
      run_step(cx, ctx, "check", name)
    else
      {:ok, Cx.say(cx, "SKIP check: #{name} is not in the justfile\n")}
    end
  end

  defp test(cx, ctx) do
    {:str, name} = Config.value(cx.policy, "just.test_recipe")

    if name in ctx.recipes do
      case run_step(cx, ctx, "test", name) do
        {:ok, cx} -> {:ok, :pass, cx}
        {:failed, cx} -> {:ok, {:blocked, "test-failed"}, cx}
      end
    else
      cx = Cx.say(cx, "FAIL test: #{name} is not in the justfile\n")
      {:ok, {:blocked, "no-test-recipe"}, cx}
    end
  end

  # Runs one recipe. Its output is printed first, then its verdict line. A recipe that cannot run at all
  # is a failed step too, with the reason.
  defp run_step(cx, ctx, label, name) do
    env = [{"VF_CONTEXT", "test"}, {"VF_WORKTREE", ctx.root}]

    case ctx.runner.(ctx.just, [name], cd: ctx.root, env: env, timeout: @recipe_timeout) do
      {:ok, {output, 0}} ->
        {:ok, Cx.say(cx, [line(output), "PASS #{label}: #{name}\n"])}

      {:ok, {output, code}} ->
        {:failed, Cx.say(cx, [line(output), "FAIL #{label}: #{name} exited #{code}\n"])}

      {:error, reason} ->
        {:failed, Cx.say(cx, "FAIL #{label}: #{name} could not run: #{inspect(reason)}\n")}
    end
  end

  # The output of a recipe ends with a newline, so the verdict line starts on its own line.
  defp line(output) do
    if output == "" or String.ends_with?(output, "\n"), do: output, else: output <> "\n"
  end
end
