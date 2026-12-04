defmodule Vf.Composite.Retest do
  @moduledoc """
  The retest of `vf sync` (C12, D7). After the topic is rebased, the quality steps of `vf test` run in the
  worktree that the rebase moved: the check recipe and the test recipe of the justfile, through
  `Vf.Quality.Test.run/4`. Each step prints its recipe's output, then its PASS, FAIL or SKIP line.

  A repository with no justfile is skipped, with a SKIP line, and the sync goes on. A failing step stops
  the sync, and so does a justfile that cannot be read, or a `just` that is not on the PATH. A stop is
  continued by `vf sync --continue`, which runs the retest again.
  """

  alias Vf.Pipeline.Cx
  alias Vf.Quality.{Recipes, Test}

  @doc """
  Runs the retest in the worktree at `path`. Returns `{:ok, cx}` when the retest passed or was skipped,
  and `{:stopped, cx, reason}` when it did not, with the reason the stop names. `cx` carries the output
  of the steps in both cases.
  """
  @spec run(Cx.t(), Path.t()) :: {:ok, Cx.t()} | {:stopped, Cx.t(), String.t()}
  def run(%Cx{} = cx, path) do
    if Recipes.justfile?(path),
      do: find_just(cx, path),
      else: {:ok, Cx.say(cx, "SKIP retest: no justfile in the repository\n")}
  end

  defp find_just(cx, path) do
    case Recipes.find_just(cx.env) do
      nil -> {:stopped, cx, "just is not on PATH: install just, then continue"}
      just -> test(cx, path, just)
    end
  end

  defp test(cx, path, just) do
    case Test.run(cx, path, just, &Vf.Exec.run/3) do
      {:ok, :pass, cx} -> {:ok, cx}
      {:ok, {:blocked, rule}, cx} -> {:stopped, cx, "the retest failed: #{rule}"}
      {:error, {:usage, message}} -> {:stopped, cx, message}
    end
  end
end
