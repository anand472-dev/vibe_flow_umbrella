defmodule Vf.Pipeline.FakeAction do
  @moduledoc """
  An `Vf.Pipeline.Action` for the pipeline tests. A run is synchronous, so the test process holds the
  description of its action in its own dictionary. `put/1` sets it, and each test has its own action.

  The defaults are a `commit` that needs a repository, changes it, and passes.
  """

  @behaviour Vf.Pipeline.Action

  @defaults %{name: "commit", needs: :repo, mutation: :commit, preflight: nil, act: nil}

  @doc "Describes the action of the calling process. The keys are `:name`, `:needs`, `:mutation`, `:preflight` and `:act`."
  @spec put(keyword()) :: :ok
  def put(fields) do
    Process.put(__MODULE__, Map.merge(@defaults, Map.new(fields)))
    :ok
  end

  @impl true
  def name, do: config().name

  @impl true
  def needs, do: config().needs

  @impl true
  def mutation, do: config().mutation

  @impl true
  def preflight(cx), do: call(:preflight, cx, fn cx -> {:ok, cx} end)

  @impl true
  def act(cx), do: call(:act, cx, fn cx -> {:ok, :pass, cx} end)

  defp call(key, cx, default) do
    case Map.fetch!(config(), key) do
      nil -> default.(cx)
      fun -> fun.(cx)
    end
  end

  defp config, do: Process.get(__MODULE__, @defaults)
end
