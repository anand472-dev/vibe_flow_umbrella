defmodule Vf.Ledger.TestGit do
  @moduledoc """
  A `Vf.Git.Backend` for the ledger tests, and the repository helpers they share. It runs the git
  CLI for real, in the directory each test gives it. It answers the callbacks the ledger calls
  (`refs/2`, `ref_tip/2`, `notes_read/3`, `notes_list/2`, `notes_add/4`, `patch_id/2` and the ref
  transaction callbacks), so the ledger is tested against real git and not against a stub.

  Every git run gets a fixed identity and no global or system config, so commits and notes are
  deterministic. Errors keep the shape of the working backend: a failed call is `{output, code}`,
  and a transaction git refuses is `{:moved, ref}` when a ref moved, or `{:failed, code, output}`.
  The handle's environment is not used.
  """

  alias Vf.Git.{Backend, RefInfo}

  @identity [
    {"GIT_AUTHOR_NAME", "vf test"},
    {"GIT_AUTHOR_EMAIL", "test@vf.invalid"},
    {"GIT_COMMITTER_NAME", "vf test"},
    {"GIT_COMMITTER_EMAIL", "test@vf.invalid"},
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_CONFIG_NOSYSTEM", "1"}
  ]

  @patch_id_script ~S(git show --no-color --format= "$VF_COMMIT" | git patch-id --stable)
  @update_ref_script ~S(printf '%s' "$VF_TX" | git update-ref -m "$VF_MESSAGE" --stdin)

  @doc "Makes `dir` a repository on `main` with one commit, and returns that commit."
  @spec init_repo(Path.t()) :: String.t()
  def init_repo(dir) do
    File.mkdir_p!(dir)
    git!(dir, ["init", "-q", "-b", "main"])
    File.write!(Path.join(dir, "README.md"), "hello\n")
    git!(dir, ["add", "README.md"])
    git!(dir, ["commit", "-q", "-m", "init"])
    git!(dir, ["rev-parse", "HEAD"])
  end

  @doc "Runs git in `dir` and returns its output, trimmed. Raises when git fails."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(dir, args) do
    case System.cmd("git", args, cd: dir, env: @identity, stderr_to_stdout: true) do
      {out, 0} -> String.trim(out)
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end

  @doc "Lists the refs that match `pattern`. An absent ref lists none."
  @spec refs(Backend.handle(), String.t()) :: {:ok, [RefInfo.t()]} | {:error, term()}
  def refs(handle, pattern) do
    format = "--format=%(refname)%09%(objectname)"

    with {:ok, out} <- run(handle, ["for-each-ref", format, pattern]) do
      {:ok,
       Enum.map(lines(out), fn line ->
         [name, oid] = String.split(line, "\t")
         %RefInfo{name: name, oid: oid}
       end)}
    end
  end

  @doc "The commit that a revision names. Its error is the failed git call."
  @spec ref_tip(Backend.handle(), String.t()) :: {:ok, String.t()} | {:error, term()}
  def ref_tip(handle, ref), do: run(handle, ["rev-parse", "--verify", ref <> "^{commit}"])

  @doc "The note on `commit`, or nil when it has none. A commit git cannot find is an error."
  @spec notes_read(Backend.handle(), String.t(), String.t()) ::
          {:ok, String.t() | nil} | {:error, term()}
  def notes_read(handle, notes_ref, commit) do
    with {:ok, _sha} <- ref_tip(handle, commit) do
      case run(handle, ["notes", "--ref", notes_ref, "show", commit]) do
        {:ok, text} -> {:ok, text}
        {:error, {_out, 1}} -> {:ok, nil}
        {:error, _reason} = error -> error
      end
    end
  end

  @doc "Every note as `{commit, blob}` pairs. A notes ref that does not exist lists none."
  @spec notes_list(Backend.handle(), String.t()) ::
          {:ok, [{String.t(), String.t()}]} | {:error, term()}
  def notes_list(handle, notes_ref) do
    with {:ok, out} <- run(handle, ["notes", "--ref", notes_ref, "list"]) do
      {:ok, Enum.map(lines(out), &note_pair/1)}
    end
  end

  @doc "Sets the note on `commit` to `text`, replacing any note there."
  @spec notes_add(Backend.handle(), String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def notes_add(handle, notes_ref, commit, text) do
    case run(handle, ["notes", "--ref", notes_ref, "add", "-f", "-m", text, commit]) do
      {:ok, _out} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @doc "The stable patch id of `commit`, or nil for a commit with no diff."
  @spec patch_id(Backend.handle(), String.t()) :: {:ok, String.t() | nil} | {:error, term()}
  def patch_id(handle, commit) do
    with {:ok, _sha} <- ref_tip(handle, commit) do
      env = [{"VF_COMMIT", commit} | @identity]

      case System.cmd("/bin/sh", ["-c", @patch_id_script],
             cd: handle.path,
             env: env,
             stderr_to_stdout: true
           ) do
        {out, 0} -> {:ok, out |> String.split() |> List.first()}
        {out, code} -> {:error, {:failed, code, out}}
      end
    end
  end

  @doc "Starts a ref transaction. Nothing moves until `ref_commit/2`."
  @spec ref_tx(Backend.handle()) :: {:ok, term()}
  def ref_tx(handle), do: {:ok, %{handle: handle, ops: []}}

  @doc "Adds a create, or an update when `old` is a commit, to the transaction."
  @spec ref_update(term(), String.t(), String.t(), :absent | String.t()) :: {:ok, term()}
  def ref_update(%{ops: ops} = tx, ref, new, :absent) do
    {:ok, %{tx | ops: ops ++ ["create #{ref} #{new}"]}}
  end

  def ref_update(%{ops: ops} = tx, ref, new, old) do
    {:ok, %{tx | ops: ops ++ ["update #{ref} #{new} #{old}"]}}
  end

  @doc "Adds a delete of `ref` at `old` to the transaction."
  @spec ref_delete(term(), String.t(), String.t()) :: {:ok, term()}
  def ref_delete(%{ops: ops} = tx, ref, old),
    do: {:ok, %{tx | ops: ops ++ ["delete #{ref} #{old}"]}}

  @doc "Commits the transaction with `message` as its reflog message. Nothing moves when git refuses."
  @spec ref_commit(term(), String.t()) :: :ok | {:error, term()}
  def ref_commit(%{ops: []}, _message), do: :ok

  def ref_commit(%{handle: handle, ops: ops}, message) do
    stdin = Enum.map_join(ops, "", &(&1 <> "\n"))
    env = [{"VF_TX", stdin}, {"VF_MESSAGE", message} | @identity]

    case System.cmd("/bin/sh", ["-c", @update_ref_script],
           cd: handle.path,
           env: env,
           stderr_to_stdout: true
         ) do
      {_out, 0} -> :ok
      {out, code} -> transaction_error(out, code)
    end
  end

  defp run(%{path: path}, args) do
    case System.cmd("git", ["-C", path | args], env: @identity, stderr_to_stdout: true) do
      {out, 0} -> {:ok, String.trim(out)}
      {out, code} -> {:error, {out, code}}
    end
  end

  defp lines(out), do: String.split(out, "\n", trim: true)

  # `git notes list` prints "<note blob> <annotated commit>" for each note.
  defp note_pair(line) do
    [blob, commit] = String.split(line, " ")
    {commit, blob}
  end

  defp transaction_error(out, code) do
    case Regex.run(~r/cannot lock ref '([^']+)'/, out) do
      [_whole, ref] -> {:error, {:moved, ref}}
      nil -> {:error, {:failed, code, out}}
    end
  end
end
