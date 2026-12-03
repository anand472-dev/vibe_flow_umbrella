defmodule Vf.Flow.Steps do
  @moduledoc """
  Runs a list of steps in order, each with the step that undoes it. When a step fails, the undo of
  every step that already ran runs, the last one first, and the failure is returned. A verb that
  writes refs, keys and worktrees in turn uses it, so a failure midway leaves nothing behind (I2, D11).
  """

  @typedoc "A step: what it does, which returns `:ok` or an error, and what undoes it once it has run."
  @type step :: {(-> :ok | {:error, term()}), (-> term())}

  @doc "Runs `steps` in order. Returns `:ok`, or the error of the first step that failed, after undoing the others."
  @spec run([step()]) :: :ok | {:error, term()}
  def run(steps) do
    Enum.reduce_while(steps, {:ok, []}, fn {do_step, undo}, {:ok, undos} ->
      case do_step.() do
        :ok -> {:cont, {:ok, [undo | undos]}}
        {:error, _reason} = error -> {:halt, rollback(undos, error)}
      end
    end)
    |> case do
      {:ok, _undos} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp rollback(undos, error) do
    Enum.each(undos, & &1.())
    error
  end
end
