defmodule Vf.Ledger do
  @moduledoc """
  The attestation ledger (C07): one note per attested commit in `refs/notes/vibeflow`, one
  attestation per line of the note.

  Reads are `tip/1`, `list/1`, `read/2`, `health/2` and `patch_id/2`. A write has three steps.
  `stage_note/2` builds the notes commit under `refs/notes/vf-tmp/<event_id>` (C07, F-10).
  `write_in_tx/3` adds the landing to a branch's ref transaction, so the branch and the note
  move together (I2). `discard/2` removes a staged note whose transaction did not land.

  Git is reached through the `Vf.Git.Backend` module the ledger holds, on the handle that
  `Vf.Git.Backend.handle/2` builds from `root` and `env`. The ledger names no implementation.

  `health/2` reports whether the notes ref exists and which commits' notes do not parse. Given a
  cache, it also reports the commits whose cache rows are missing or stale (`Vf.Ledger.Cache`).
  """

  alias Vf.Git.Backend
  alias Vf.Ledger.{Attestation, Cache, Note, Staged}

  @notes_ref "refs/notes/vibeflow"
  @staging_prefix "refs/notes/vf-tmp/"
  @stage_message "vf: stage note"
  @discard_message "vf: discard staged note"

  @enforce_keys [:root, :backend]
  defstruct [:root, :backend, env: %{}]

  @type t :: %__MODULE__{root: Path.t(), backend: module(), env: Backend.env()}
  @type ledger_error ::
          {:malformed, String.t()} | {:git, term()} | {:ref_tx, term()} | {:cache, Cache.error()}
  @type health :: %{
          optional(:cache_rows_missing) => [String.t()],
          notes_ref_present: boolean(),
          unparseable_notes: [String.t()]
        }

  @doc "The notes ref this ledger keeps its attestations in."
  @spec notes_ref() :: String.t()
  def notes_ref, do: @notes_ref

  @doc "The commit that `refs/notes/vibeflow` points at, or nil when the ref does not exist."
  @spec tip(t()) :: {:ok, String.t() | nil} | {:error, ledger_error()}
  def tip(%__MODULE__{} = ledger), do: ref_oid(ledger, @notes_ref)

  @doc "Every note as `{commit, blob}` pairs. An absent notes ref lists none."
  @spec list(t()) :: {:ok, [{String.t(), String.t()}]} | {:error, ledger_error()}
  def list(%__MODULE__{} = ledger) do
    git(ledger.backend.notes_list(handle(ledger), @notes_ref))
  end

  @doc """
  The attestations of `commit`, one per line of its note. A commit with no note has none.
  A line that does not parse makes the whole read `{:malformed, commit}` (I4): a note is never
  read partly.
  """
  @spec read(t(), String.t()) :: {:ok, [Attestation.t()]} | {:error, ledger_error()}
  def read(%__MODULE__{} = ledger, commit) do
    case git(ledger.backend.notes_read(handle(ledger), @notes_ref, commit)) do
      {:ok, nil} -> {:ok, []}
      {:ok, note} -> decode(note, commit)
      {:error, _reason} = error -> error
    end
  end

  @doc """
  The ledger's health: whether the notes ref exists, and the commits whose notes do not parse.
  With `cache: store` (a `Vf.Ledger.Cache` handle), it also lists `cache_rows_missing`: the
  commits whose cache row is absent or was built from another note (I5). A git failure, or an
  unreadable cache, is returned as an error, not counted as a bad note.
  """
  @spec health(t(), keyword()) :: {:ok, health()} | {:error, ledger_error()}
  def health(%__MODULE__{} = ledger, opts \\ []) do
    with {:ok, tip} <- tip(ledger),
         {:ok, pairs} <- list(ledger),
         {:ok, unparseable} <- unparseable(ledger, pairs),
         {:ok, cache} <- cache_report(pairs, Keyword.get(opts, :cache)) do
      {:ok, Map.merge(%{notes_ref_present: tip != nil, unparseable_notes: unparseable}, cache)}
    end
  end

  @doc """
  The stable patch id of `commit`. It survives a rebase onto a new parent, which is how a
  rewrite is told from a bypass (C10). nil for a commit with no diff.
  """
  @spec patch_id(t(), String.t()) :: {:ok, String.t() | nil} | {:error, ledger_error()}
  def patch_id(%__MODULE__{} = ledger, commit) do
    git(ledger.backend.patch_id(handle(ledger), commit))
  end

  @doc """
  Stages the note for `attestation` at `refs/notes/vf-tmp/<event_id>` (C07, F-10). The staged
  notes commit is the current `refs/notes/vibeflow` with the note added. A note the commit
  already has keeps its lines, and the new line follows them. Nothing lands until `write_in_tx/3`
  joins the staged note to a ref transaction and that transaction commits.
  """
  @spec stage_note(t(), Attestation.t()) :: {:ok, Staged.t()} | {:error, ledger_error()}
  def stage_note(%__MODULE__{} = ledger, %Attestation{} = attestation) do
    ref = @staging_prefix <> attestation.event_id

    with {:ok, old} <- tip(ledger),
         {:ok, text} <- note_text(ledger, attestation),
         :ok <- copy_tip(ledger, ref, old) do
      write_staging(ledger, ref, old, attestation.commit, text)
    end
  end

  @doc """
  Adds the landing of `staged` to the ref transaction `tx`, a transaction of the ledger's backend
  (`Vf.Git.Backend.ref_tx/1`). `refs/notes/vibeflow` moves from the value it had when the note was
  staged to the staged commit, and the staging ref is deleted. Writes nothing until `tx` is
  committed. If the commit fails, call `discard/2`.
  """
  @spec write_in_tx(t(), Backend.ref_tx(), Staged.t()) ::
          {:ok, Backend.ref_tx()} | {:error, ledger_error()}
  def write_in_tx(%__MODULE__{} = ledger, tx, %Staged{ref: ref, commit: commit, old: old}) do
    backend = ledger.backend

    with {:ok, tx} <- tx_result(backend.ref_update(tx, @notes_ref, commit, old || :absent)) do
      tx_result(backend.ref_delete(tx, ref, commit))
    end
  end

  @doc """
  Removes a staged note whose transaction did not land, so no temporary ref is left behind
  (C07, L-12). The staging ref must still hold the staged commit.
  """
  @spec discard(t(), Staged.t()) :: :ok | {:error, ledger_error()}
  def discard(%__MODULE__{} = ledger, %Staged{ref: ref, commit: commit}) do
    backend = ledger.backend

    with {:ok, tx} <- tx_result(backend.ref_tx(handle(ledger))),
         {:ok, tx} <- tx_result(backend.ref_delete(tx, ref, commit)) do
      commit_tx(ledger, tx, @discard_message)
    end
  end

  defp cache_report(_pairs, nil), do: {:ok, %{}}

  defp cache_report(pairs, store) do
    case Cache.missing(store, pairs) do
      {:ok, missing} -> {:ok, %{cache_rows_missing: missing}}
      {:error, reason} -> {:error, {:cache, reason}}
    end
  end

  defp decode(note, commit) do
    case Note.decode(note) do
      {:ok, attestations} -> {:ok, attestations}
      {:error, {:malformed, _line}} -> {:error, {:malformed, commit}}
    end
  end

  defp unparseable(ledger, pairs) do
    pairs
    |> Enum.reduce_while({:ok, []}, fn {commit, _blob}, {:ok, acc} ->
      case read(ledger, commit) do
        {:ok, _attestations} -> {:cont, {:ok, acc}}
        {:error, {:malformed, _commit}} -> {:cont, {:ok, [commit | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, Enum.reverse(found)}
      error -> error
    end
  end

  # The note the staged commit will hold for this commit: the line alone, or the existing lines
  # followed by the new one.
  defp note_text(ledger, %Attestation{commit: commit} = attestation) do
    line = Note.encode(attestation)

    case git(ledger.backend.notes_read(handle(ledger), @notes_ref, commit)) do
      {:ok, nil} -> {:ok, line}
      {:ok, existing} -> append_line(existing, commit, line)
      {:error, _reason} = error -> error
    end
  end

  defp append_line(existing, commit, line) do
    with {:ok, _attestations} <- decode(existing, commit) do
      {:ok, String.trim_trailing(existing, "\n") <> "\n" <> line}
    end
  end

  # The staging ref starts at the ledger's current notes commit. Without notes, it must not
  # exist already: a leftover staging ref would become the parent of the new notes commit.
  defp copy_tip(ledger, ref, nil) do
    with {:ok, sha} <- ref_oid(ledger, ref) do
      if sha, do: {:error, {:ref_tx, {:moved, ref}}}, else: :ok
    end
  end

  defp copy_tip(ledger, ref, sha) do
    backend = ledger.backend

    with {:ok, tx} <- tx_result(backend.ref_tx(handle(ledger))),
         {:ok, tx} <- tx_result(backend.ref_update(tx, ref, sha, :absent)) do
      commit_tx(ledger, tx, @stage_message)
    end
  end

  defp write_staging(ledger, ref, old, commit, text) do
    case add_to_staging(ledger, ref, commit, text) do
      {:ok, sha} ->
        {:ok, %Staged{ref: ref, commit: sha, old: old}}

      # coveralls-ignore-start
      # git accepts the commit that notes_read has just read, so a refused add is not forced from
      # a test. The staging ref then holds `old`, or does not exist, and it is removed the way
      # discard/2 removes a staged note.
      {:error, _reason} = error ->
        if old, do: discard(ledger, %Staged{ref: ref, commit: old})
        error

        # coveralls-ignore-stop
    end
  end

  defp add_to_staging(ledger, ref, commit, text) do
    backend = ledger.backend

    with :ok <- git(backend.notes_add(handle(ledger), ref, commit, text)) do
      git(backend.ref_tip(handle(ledger), ref))
    end
  end

  # The object a ref points at, or nil when the ref does not exist. `refs/2` lists nothing for an
  # absent ref, so no backend error has to be matched to tell an absent ref from a failed read.
  defp ref_oid(ledger, ref) do
    with {:ok, refs} <- git(ledger.backend.refs(handle(ledger), ref)) do
      {:ok, Enum.find_value(refs, &(&1.name == ref && &1.oid))}
    end
  end

  defp commit_tx(ledger, tx, message), do: tx_result(ledger.backend.ref_commit(tx, message))

  defp handle(%__MODULE__{root: root, env: env}), do: Backend.handle(root, env)

  defp git({:error, reason}), do: {:error, {:git, reason}}
  defp git(result), do: result

  defp tx_result({:error, reason}), do: {:error, {:ref_tx, reason}}
  defp tx_result(result), do: result
end
