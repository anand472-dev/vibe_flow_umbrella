defmodule Vf.Ledger.Cache do
  @moduledoc """
  The attested cache (C07, ADR-E14): a derived index of the ledger, one row per attested commit,
  kept in one JSON document, `<state>/state/attested.json`. It is never the source of truth (I5).
  `rebuild/2` makes it again from the notes, and `missing/2` lists the commits whose rows are
  absent or stale.

  Rows are keyed by repository and commit, so one document can hold several repositories. Each
  write rewrites the whole document: a temporary file is synced and renamed over the old one, so
  a crash keeps either the old document or the new one (ADR-E14). There is no lock.

  A row keeps the note line it was built from in `lines`, and the blob of the note in
  `note_blob`. The state path is the caller's. Resolving `VF_STATE_DIR` is not built yet.
  """

  alias Vf.Ledger
  alias Vf.Ledger.{Attestation, Note}

  @version 1
  @verdicts [:pass, :override, :blocked]

  defstruct [:path, :repo_id]

  @type t :: %__MODULE__{path: Path.t(), repo_id: String.t()}
  @type row :: %{
          repo_id: String.t(),
          commit: String.t(),
          patch_id: String.t() | nil,
          branch_instance: String.t() | nil,
          result: :pass | :override | :blocked,
          lines: String.t(),
          note_blob: String.t() | nil
        }
  @type error :: {:io, term()} | {:malformed, Path.t()}

  @doc "A handle on the cache document at `path`, for the repository `repo_id`."
  @spec open(Path.t(), String.t()) :: t()
  def open(path, repo_id), do: %__MODULE__{path: path, repo_id: repo_id}

  @doc """
  Stores the row for the attestation's commit, replacing any row there. `note_blob` is the blob
  of the note the attestation came from.
  """
  @spec upsert(t(), Attestation.t(), String.t() | nil) :: :ok | {:error, error()}
  def upsert(%__MODULE__{} = store, %Attestation{commit: commit} = attestation, note_blob) do
    update_repo(store, &Map.put(&1, commit, row_json(attestation, note_blob)))
  end

  @doc "The row for `commit`, or nil when there is none."
  @spec lookup(t(), String.t()) :: {:ok, row() | nil} | {:error, error()}
  def lookup(%__MODULE__{} = store, commit) do
    with {:ok, rows} <- repo_rows(store) do
      case Map.fetch(rows, commit) do
        {:ok, json} -> to_row(store, json)
        :error -> {:ok, nil}
      end
    end
  end

  @doc "The rows whose patch id is `patch_id`, in no particular order."
  @spec by_patch(t(), String.t() | nil) :: {:ok, [row()]} | {:error, error()}
  def by_patch(%__MODULE__{} = store, patch_id) do
    with {:ok, rows} <- repo_rows(store) do
      rows
      |> Map.values()
      |> Enum.filter(&(&1["patch_id"] == patch_id))
      |> to_rows(store)
    end
  end

  @doc "Removes the row for `commit`, if there is one."
  @spec delete(t(), String.t()) :: :ok | {:error, error()}
  def delete(%__MODULE__{} = store, commit), do: update_repo(store, &Map.delete(&1, commit))

  @doc """
  The commits in `pairs` (`{commit, note blob}`, as `Vf.Ledger.list/1` gives them) whose row is
  absent or was built from another note blob. `Vf.Ledger.health/2` reports them.
  """
  @spec missing(t(), [{String.t(), String.t()}]) :: {:ok, [String.t()]} | {:error, error()}
  def missing(%__MODULE__{} = store, pairs) do
    with {:ok, rows} <- repo_rows(store) do
      {:ok, for({commit, blob} <- pairs, get_in(rows, [commit, "note_blob"]) != blob, do: commit)}
    end
  end

  @doc """
  Makes this repository's rows again from the notes: one row per attested commit, built from the
  last attestation line of its note. Rows for commits no longer in the ledger are dropped. A note
  that does not parse fails the rebuild, and nothing is written.
  """
  @spec rebuild(t(), Ledger.t()) :: :ok | {:error, Ledger.ledger_error() | error()}
  def rebuild(%__MODULE__{} = store, %Ledger{} = ledger) do
    with {:ok, pairs} <- Ledger.list(ledger),
         {:ok, rows} <- rows_from_notes(ledger, pairs) do
      update_repo(store, fn _previous -> rows end)
    end
  end

  defp rows_from_notes(ledger, pairs) do
    Enum.reduce_while(pairs, {:ok, %{}}, fn {commit, blob}, {:ok, rows} ->
      case Ledger.read(ledger, commit) do
        {:ok, attestations} ->
          rows = Enum.reduce(attestations, rows, &Map.put(&2, commit, row_json(&1, blob)))
          {:cont, {:ok, rows}}

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
  end

  defp row_json(%Attestation{} = attestation, note_blob) do
    %{
      "commit" => attestation.commit,
      "patch_id" => attestation.patch_id,
      "branch_instance" => attestation.branch_instance,
      "result" => Atom.to_string(attestation.gates.result),
      "lines" => Note.encode(attestation),
      "note_blob" => note_blob
    }
  end

  defp to_row(%__MODULE__{} = store, json) do
    case Enum.find(@verdicts, &(Atom.to_string(&1) == json["result"])) do
      nil ->
        {:error, {:malformed, store.path}}

      result ->
        {:ok,
         %{
           repo_id: store.repo_id,
           commit: json["commit"],
           patch_id: json["patch_id"],
           branch_instance: json["branch_instance"],
           result: result,
           lines: json["lines"],
           note_blob: json["note_blob"]
         }}
    end
  end

  defp to_rows(jsons, store) do
    Enum.reduce_while(jsons, {:ok, []}, fn json, {:ok, acc} ->
      case to_row(store, json) do
        {:ok, row} -> {:cont, {:ok, [row | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp repo_rows(%__MODULE__{} = store) do
    with {:ok, doc} <- load(store.path) do
      {:ok, Map.get(doc["repos"], store.repo_id, %{})}
    end
  end

  # Reads the repository's rows, applies `change` to them, and writes the document back.
  defp update_repo(%__MODULE__{} = store, change) do
    with {:ok, doc} <- load(store.path) do
      rows = Map.get(doc["repos"], store.repo_id, %{})
      save(store.path, put_in(doc, ["repos", store.repo_id], change.(rows)))
    end
  end

  defp load(path) do
    case File.read(path) do
      {:ok, text} -> parse(text, path)
      {:error, :enoent} -> {:ok, %{"v" => @version, "repos" => %{}}}
      {:error, reason} -> {:error, {:io, reason}}
    end
  end

  defp parse(text, path) do
    case JSON.decode(text) do
      {:ok, %{"v" => @version, "repos" => repos} = doc} when is_map(repos) -> {:ok, doc}
      _other -> {:error, {:malformed, path}}
    end
  end

  defp save(path, doc) do
    tmp = path <> ".tmp"

    with :ok <- io(File.mkdir_p(Path.dirname(path))),
         :ok <- io(write_synced(tmp, JSON.encode!(doc))) do
      io(File.rename(tmp, path))
    end
  end

  defp write_synced(path, text) do
    with {:ok, result} <- File.open(path, [:write, :binary], &write_and_sync(&1, text)),
         do: result
  end

  defp write_and_sync(io, text) do
    with :ok <- IO.binwrite(io, text), do: :file.sync(io)
  end

  defp io({:error, reason}), do: {:error, {:io, reason}}
  defp io(ok), do: ok
end
