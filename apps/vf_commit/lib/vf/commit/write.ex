defmodule Vf.Commit.Write do
  @moduledoc """
  The write of a commit (C19, steps 4 and 5). The commit object of the index is made on the branch's
  tip, signed as the configuration says (`Vf.Sign`), with no ref moved. The attestation note of that
  commit is staged (C07). One ref transaction then moves the branch and the note together (I2).

  When the branch moved while the commit was made, the branch did not move and nothing is recorded:
  the staged note is discarded, and the result is `{:moved, _}`. The index is never changed here.
  """

  alias Vf.Commit.Diff
  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, GateResult}
  alias Vf.Pipeline.{Cx, Reflog}
  alias Vf.Schema
  alias Vf.Sign

  @type landed :: %{sha: String.t(), parent: String.t() | nil}

  @doc """
  Writes the commit of `message` on `branch`, for the context `cx`, whose gate has passed. It returns
  `{:ok, landed}` when the branch moved to the new commit, `{:moved, landed}` when the branch moved
  away from its parent first, and `{:error, words}` for any other failure. Nothing moves on an error.
  """
  @spec land(Cx.t(), String.t(), String.t()) ::
          {:ok, landed()} | {:moved, landed()} | {:error, String.t()}
  def land(%Cx{repo: repo} = cx, branch, message) do
    ledger = %Ledger{root: repo.root, backend: repo.backend, env: repo.handle.env}
    ref = "refs/heads/" <> branch

    with {:ok, parent} <- check(tip(repo, ref), "read #{ref}"),
         {:ok, tree} <- check(repo.backend.index_tree(repo.handle), "write the index tree"),
         {:ok, sha} <- check(sign(repo, parent, message), "make the commit"),
         {:ok, patch_id} <- check(Ledger.patch_id(ledger, sha), "read the patch id"),
         {:ok, staged} <-
           check(
             Ledger.stage_note(ledger, attestation(cx, sha, tree, patch_id)),
             "stage the attestation"
           ) do
      move(cx, repo, ledger, staged, ref, parent, sha)
    end
  end

  defp sign(repo, parent, message) do
    Sign.commit_tree(repo.backend, repo.handle, parent, message, :unset)
  end

  # The branch and the staged note move in one transaction. A failure discards the staged note, and
  # then the branch is read: a tip that is not the parent means the branch moved during the commit.
  defp move(cx, repo, ledger, staged, ref, parent, sha) do
    case update(cx, repo, ledger, staged, ref, parent, sha) do
      :ok ->
        {:ok, %{sha: sha, parent: parent}}

      {:error, reason} ->
        _discarded = Ledger.discard(ledger, staged)

        case tip(repo, ref) do
          {:ok, current} when current != parent ->
            {:moved, %{sha: sha, parent: parent}}

          _unmoved_or_unknown ->
            {:error, "could not move #{ref}: #{Diff.describe(reason)}"}
        end
    end
  end

  defp update(cx, repo, ledger, staged, ref, parent, sha) do
    backend = repo.backend
    reflog = Reflog.message("commit", cx.event_id)

    with {:ok, tx} <- backend.ref_tx(repo.handle),
         {:ok, tx} <- backend.ref_update(tx, ref, sha, old(parent)),
         {:ok, tx} <- Ledger.write_in_tx(ledger, tx, staged) do
      backend.ref_commit(tx, reflog)
    end
  end

  defp old(nil), do: :absent
  defp old(parent), do: parent

  defp tip(repo, ref) do
    case repo.backend.refs(repo.handle, ref) do
      {:ok, refs} -> {:ok, Enum.find_value(refs, &(&1.name == ref && &1.oid))}
      {:error, _reason} = error -> error
    end
  end

  defp check({:ok, value}, _what), do: {:ok, value}
  defp check({:error, reason}, what), do: {:error, "could not #{what}: #{Diff.describe(reason)}"}

  defp attestation(cx, sha, tree, patch_id) do
    %Attestation{
      v: Schema.schema_version(),
      commit: sha,
      tree: tree,
      patch_id: patch_id,
      actor: cx.actor,
      gates: %GateResult{result: :pass, rules_failed: [], tests_passed: true},
      event_id: cx.event_id,
      vf_version: to_string(Application.spec(:vf_pipeline, :vsn))
    }
  end
end
