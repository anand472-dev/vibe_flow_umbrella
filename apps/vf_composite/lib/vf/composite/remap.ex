defmodule Vf.Composite.Remap do
  @moduledoc """
  The attestation remap of a rebase (C12, I3, S2 section 5.3). When a rebase has replayed commits that
  carry attestations, each attestation is copied onto the commit that replaced its commit. The copy
  names the commit it came from (`rebased_from`), the event that made the copy (`remap_event`), and
  whether the content changed (`content_changed`, true when the patch id differs). The attestations on
  the old commits stay where they are.

  The commits pair by position when the rebase kept every one. When it dropped some, a commit pairs
  with the new commit that has the same patch id, and a commit with no partner is dropped, so its
  attestations stay on it. A copy lands as its own note commit, `Vf.Ledger.stage_note/2` and then
  `Vf.Ledger.write_in_tx/3`, one after another, because each note commit builds on the one before it.
  A copy that is already on its new commit is not written again, so a remap that stopped half way
  finishes when it is run again.
  """

  alias Vf.Composite.Git
  alias Vf.Flow.FlowError
  alias Vf.Ledger
  alias Vf.Pipeline.{Reflog, Repo}

  @typedoc "The rebase a run made: the branch, the commit it had, and the commit it was rebased onto."
  @type rebase :: %{branch: String.t(), head: String.t(), upstream: String.t()}

  @doc """
  Copies the attestations of the commits that the rebase `rebase` replayed onto their new commits.
  `event_id` is the event that makes the copies, and `command` names the reflog entries.
  """
  @spec run(Repo.t(), String.t(), String.t(), rebase()) :: :ok | {:error, FlowError.t()}
  def run(%Repo{} = repo, command, event_id, %{branch: branch, head: head, upstream: upstream}) do
    ledger = ledger(repo)

    with {:ok, new_tip} <- Git.require_branch(repo, branch),
         {:ok, old} <- Git.own_commits(repo, head, upstream),
         {:ok, new} <- Git.own_commits(repo, new_tip, upstream),
         {:ok, pairs} <- pairs(ledger, old, new) do
      Enum.reduce_while(pairs, :ok, fn {old_commit, new_commit}, :ok ->
        remap_commit(repo, ledger, command, event_id, old_commit, new_commit) |> continue()
      end)
    end
  end

  # A step's result continues the walk on :ok and stops it on an error.
  defp continue(:ok), do: {:cont, :ok}
  defp continue({:error, _reason} = error), do: {:halt, error}

  # Same length: the rebase kept every commit, in order. Otherwise pair by patch id.
  defp pairs(_ledger, old, new) when length(old) == length(new), do: {:ok, Enum.zip(old, new)}

  defp pairs(ledger, old, new) do
    with {:ok, old_ids} <- patch_ids(ledger, old),
         {:ok, new_ids} <- patch_ids(ledger, new) do
      {:ok, match(old_ids, new_ids, [])}
    end
  end

  defp patch_ids(ledger, commits) do
    Enum.reduce_while(commits, {:ok, []}, fn commit, {:ok, acc} ->
      case Ledger.patch_id(ledger, commit) do
        {:ok, id} ->
          {:cont, {:ok, [{commit, id} | acc]}}

        {:error, reason} ->
          {:halt, {:error, FlowError.failed("could not read the patch of #{commit}", reason)}}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, Enum.reverse(found)}
      error -> error
    end
  end

  defp match([], _new, acc), do: Enum.reverse(acc)

  defp match([{old_commit, id} | rest], new, acc) do
    case Enum.find(new, fn {_commit, new_id} -> new_id == id end) do
      nil ->
        match(rest, new, acc)

      {new_commit, _new_id} = hit ->
        match(rest, List.delete(new, hit), [{old_commit, new_commit} | acc])
    end
  end

  defp remap_commit(repo, ledger, command, event_id, old_commit, new_commit) do
    with {:ok, attestations} <- read(ledger, old_commit),
         {:ok, present} <- read(ledger, new_commit) do
      attestations
      |> Enum.reject(&copied?(present, old_commit, &1))
      |> Enum.reduce_while(:ok, fn attestation, :ok ->
        copy(repo, ledger, command, event_id, attestation, old_commit, new_commit) |> continue()
      end)
    end
  end

  defp copied?(present, old_commit, attestation) do
    Enum.any?(present, &(&1.rebased_from == old_commit and &1.event_id == attestation.event_id))
  end

  defp copy(repo, ledger, command, event_id, attestation, old_commit, new_commit) do
    with {:ok, tree} <- Git.tree(repo, new_commit),
         {:ok, old_id} <- patch_id(ledger, old_commit),
         {:ok, new_id} <- patch_id(ledger, new_commit) do
      copy = %{
        attestation
        | commit: new_commit,
          tree: tree,
          patch_id: new_id,
          rebased_from: old_commit,
          remap_event: event_id,
          content_changed: old_id != new_id
      }

      land(repo, ledger, copy, Reflog.message(command, event_id))
    end
  end

  # One note commit per copy: stage it, add it to a transaction with the ref move, and commit. A failed
  # commit discards the staged note, so no staging ref is left behind.
  defp land(repo, ledger, copy, message) do
    case Ledger.stage_note(ledger, copy) do
      {:ok, staged} ->
        case write(repo, ledger, staged, message) do
          :ok ->
            :ok

          {:error, reason} ->
            _discarded = Ledger.discard(ledger, staged)

            {:error,
             FlowError.failed("could not write the remapped note of #{copy.commit}", reason)}
        end

      {:error, reason} ->
        {:error, FlowError.failed("could not stage the remapped note of #{copy.commit}", reason)}
    end
  end

  defp write(repo, ledger, staged, message) do
    backend = repo.backend

    with {:ok, tx} <- backend.ref_tx(repo.handle),
         {:ok, tx} <- Ledger.write_in_tx(ledger, tx, staged) do
      backend.ref_commit(tx, message)
    end
  end

  defp read(ledger, commit) do
    case Ledger.read(ledger, commit) do
      {:ok, attestations} ->
        {:ok, attestations}

      {:error, reason} ->
        {:error, FlowError.failed("could not read the attestations of #{commit}", reason)}
    end
  end

  defp patch_id(ledger, commit) do
    case Ledger.patch_id(ledger, commit) do
      {:ok, id} ->
        {:ok, id}

      {:error, reason} ->
        {:error, FlowError.failed("could not read the patch of #{commit}", reason)}
    end
  end

  defp ledger(%Repo{root: root, backend: backend, handle: handle}),
    do: %Ledger{root: root, backend: backend, env: handle.env}
end
