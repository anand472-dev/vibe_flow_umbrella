defmodule Vf.Flow.Log do
  @moduledoc """
  `vf log` (C11, FB-12): lists the commits of the current topic branch that its base does not have,
  each marked by whether the ledger attests it. The mark is read the way the ledger reads a commit
  (`Vf.Ledger.read/2`). The base of a topic is the one it started from, and the base of `dev` is its
  parent, `master`. The command is read-only (I4). The output is `Vf.Flow.LogView.render/1`.
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Flow.{FlowConfig, FlowError, LogView, Store}
  alias Vf.Ledger
  alias Vf.Pipeline.{Cx, Repo}

  @impl true
  def name, do: "log"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: nil

  @impl true
  def preflight(%Cx{argv: [_name | args], repo: %Repo{} = repo} = cx) do
    with :ok <- no_arguments(args),
         {:ok, _cfg} <- FlowConfig.load_initialized(repo),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{repo: %Repo{} = repo} = cx) do
    with {:ok, _cfg} <- FlowConfig.load_initialized(repo),
         {:ok, branch} <- current_branch(repo),
         {:ok, base} <- base_of(repo, branch),
         {:ok, head_tip} <- tip(repo, branch),
         {:ok, base_tip} <- tip(repo, base),
         {:ok, commits} <- Store.log_range(repo, head_tip, base_tip),
         {:ok, entries} <- marks(repo, commits) do
      {:ok, :pass,
       Cx.say(cx, LogView.render(%LogView{branch: branch, base: base, entries: entries}))}
    end
  end

  defp no_arguments([]), do: :ok
  defp no_arguments(_args), do: {:error, FlowError.usage("log takes no arguments")}

  defp current_branch(repo) do
    case Store.head_branch(repo) do
      {:ok, nil} -> {:error, FlowError.refused("HEAD is detached: check out a topic branch")}
      {:ok, branch} -> {:ok, branch}
      {:error, _reason} = error -> error
    end
  end

  # A topic records its base in its own key. A base branch has its parent in its key, and master has none.
  defp base_of(repo, branch) do
    with {:ok, settings} <- Store.config(repo, "^gitflow\\.branch\\.") do
      settings = Map.new(settings)

      case settings["gitflow.branch.#{branch}.base"] ||
             settings["gitflow.branch.#{branch}.parent"] do
        nil -> {:error, FlowError.refused("#{branch} has no base to log against")}
        base -> {:ok, base}
      end
    end
  end

  defp tip(repo, branch) do
    case Store.tip(repo, branch) do
      {:ok, nil} -> {:error, FlowError.refused("branch #{branch} does not exist")}
      {:ok, commit} -> {:ok, commit}
      {:error, _reason} = error -> error
    end
  end

  defp marks(repo, commits) do
    ledger = %Ledger{root: repo.root, backend: repo.backend, env: repo.handle.env}

    commits
    |> Enum.reduce_while({:ok, []}, fn commit, {:ok, acc} ->
      case Ledger.read(ledger, commit.oid) do
        {:ok, attestations} ->
          {:cont, {:ok, [entry(attestations, commit) | acc]}}

        {:error, reason} ->
          {:halt,
           {:error, FlowError.failed("could not read the attestations of #{commit.oid}", reason)}}
      end
    end)
    |> case do
      {:ok, entries} -> {:ok, Enum.reverse(entries)}
      {:error, _reason} = error -> error
    end
  end

  defp entry([], commit), do: %{mark: "·", oid: commit.oid, subject: commit.subject}

  defp entry([_attestation | _rest], commit),
    do: %{mark: "✓", oid: commit.oid, subject: commit.subject}
end
