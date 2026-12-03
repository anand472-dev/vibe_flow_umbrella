defmodule Vf.Git.Wrapper do
  @moduledoc """
  The working git backend (design vf_interface §4, ADR-E17). It answers the
  `Vf.Git.Backend` callbacks with the vendored git wrapper (`Git`). Every git process
  runs through `Vf.Git.Runner` and then `Vf.Exec`.

  Every callback is answered by the vendored library, or by a raw git call through
  `Vf.Exec` where the library has no function. A callback that cannot run returns an error
  and never falls back to another implementation (R2).

  A ref transaction is written to `git update-ref --stdin`. `Vf.Exec` refuses stdin, so the
  script runs in `/bin/sh` with the text in an environment variable (D-ref-stdin).

  `show_file/3` returns the text trimmed of surrounding whitespace, because the vendored
  wrapper trims the output of `cat-file -p`.
  """

  @behaviour Vf.Git.Backend

  @timeout 30_000
  @rebase_dirs ["rebase-merge", "rebase-apply"]
  @update_ref_script ~S(printf '%s' "$VF_TX" | git update-ref -m "$VF_MESSAGE" --stdin)
  @patch_id_script ~S(git show --no-color --format= "$VF_COMMIT" | git patch-id --stable)

  @impl true
  def status(handle), do: Git.status(config: config(handle))

  @impl true
  def root(handle), do: Git.rev_parse(show_toplevel: true, config: config(handle))

  @impl true
  def head(handle) do
    path = handle.path
    cfg = config(handle)

    with {:ok, raw_git_dir} <- Git.rev_parse(git_dir: true, config: cfg),
         {:ok, raw_common_dir} <- Git.rev_parse(git_common_dir: true, config: cfg),
         {:ok, abbrev} <- Git.rev_parse(abbrev_ref: true, ref: "HEAD", config: cfg) do
      # git reports a relative directory from the top of the checkout, so expand both
      # against the same path before comparing or reading inside them.
      git_dir = Path.expand(raw_git_dir, path)
      stopped = stopped_branch(git_dir)

      {:ok,
       %{
         branch: branch(stopped, abbrev),
         linked?: Path.expand(raw_common_dir, path) != git_dir,
         rebasing?: rebasing?(git_dir)
       }}
    end
  end

  @impl true
  def ref_tip(handle, ref), do: Git.rev_parse(verify: true, ref: ref <> "^{commit}", config: config(handle))

  @impl true
  def config_list(handle, pattern) do
    regex = Regex.compile!(pattern)

    with {:ok, entries} <- Git.git_config(list: true, local: true, config: config(handle)) do
      {:ok, Enum.filter(entries, fn {name, _value} -> Regex.match?(regex, name) end)}
    end
  end

  @impl true
  def show_file(handle, ref, file), do: Git.cat_file("#{ref}:#{file}", print: true, config: config(handle))

  @impl true
  def ref_tx(handle), do: {:ok, %{handle: handle, ops: []}}

  @impl true
  def ref_update(%{ops: ops} = tx, reference, new, :absent) do
    {:ok, %{tx | ops: ops ++ ["create #{reference} #{new}"]}}
  end

  def ref_update(%{ops: ops} = tx, reference, new, old) do
    {:ok, %{tx | ops: ops ++ ["update #{reference} #{new} #{old}"]}}
  end

  @impl true
  def ref_delete(%{ops: ops} = tx, reference, old) do
    {:ok, %{tx | ops: ops ++ ["delete #{reference} #{old}"]}}
  end

  @impl true
  def ref_commit(%{ops: []}, _message), do: :ok

  def ref_commit(%{handle: handle, ops: ops}, message) do
    env = [{"VF_TX", Enum.join(ops, "\n") <> "\n"}, {"VF_MESSAGE", message}] ++ path_env(handle)

    with {:ok, {output, code}} <- Vf.Exec.run("/bin/sh", ["-c", @update_ref_script], cd: handle.path, env: env, timeout: @timeout) do
      if code == 0, do: :ok, else: transaction_error(output, code)
    end
  end

  @impl true
  def notes_read(handle, notes_ref, commit) do
    # git exits 1 both for a commit with no note and for a commit it cannot find, so the
    # commit is checked first.
    with {:ok, _sha} <- ref_tip(handle, commit) do
      case Git.notes(show: commit, notes_ref: notes_ref, config: config(handle)) do
        {:error, {_output, 1}} -> {:ok, nil}
        result -> result
      end
    end
  end

  @impl true
  def notes_list(handle, notes_ref) do
    with {:ok, entries} <- Git.notes(list: true, notes_ref: notes_ref, config: config(handle)) do
      {:ok, Enum.map(entries, &{&1.commit_sha, &1.note_sha})}
    end
  end

  @impl true
  def notes_add(handle, notes_ref, commit, text) do
    with {:ok, :done} <-
           Git.notes(
             add: true,
             message: text,
             ref: commit,
             force: true,
             notes_ref: notes_ref,
             config: config(handle)
           ) do
      :ok
    end
  end

  @impl true
  def patch_id(handle, commit) do
    env = [{"VF_COMMIT", commit}] ++ path_env(handle)

    with {:ok, _sha} <- ref_tip(handle, commit),
         {:ok, {output, code}} <- Vf.Exec.run("/bin/sh", ["-c", @patch_id_script], cd: handle.path, env: env, timeout: @timeout) do
      if code == 0, do: {:ok, first_id(output)}, else: {:error, {:failed, code, output}}
    end
  end

  defp first_id(output), do: output |> String.split() |> List.first()

  # The git binary is found on the PATH of the handle's environment (DR-I4). Without a PATH in it,
  # the library finds git itself. When the PATH has no git, the name below does not exist, so the
  # call fails with a spawn error.
  defp config(%{path: path, env: env}) do
    Git.Config.new([working_dir: path, runner: Vf.Git.Runner, timeout: @timeout] ++ binary_option(env))
  end

  defp binary_option(%{"PATH" => path}), do: [binary: find_git(path)]
  defp binary_option(_env), do: []

  defp find_git(path) do
    case :os.find_executable(~c"git", String.to_charlist(path)) do
      false -> "/nonexistent/git"
      found -> List.to_string(found)
    end
  end

  defp path_env(%{env: %{"PATH" => path}}), do: [{"PATH", path}]
  defp path_env(_handle), do: []

  # A lock another process holds is :locked. A ref that is not at its expected value is
  # {:moved, ref}. Any other failure is a failed git call, with its output.
  defp transaction_error(output, code) do
    cond do
      output =~ ~r/Unable to create .*\.lock/ -> {:error, :locked}
      ref = moved_ref(output) -> {:error, {:moved, ref}}
      true -> {:error, {:failed, code, output}}
    end
  end

  defp moved_ref(output) do
    case Regex.run(~r/cannot lock ref '([^']+)'/, output) do
      [_whole, ref] -> ref
      nil -> nil
    end
  end

  defp rebasing?(git_dir), do: Enum.any?(@rebase_dirs, &File.dir?(Path.join(git_dir, &1)))

  # The branch of a stopped rebase is in its head-name file.
  defp stopped_branch(git_dir) do
    Enum.find_value(@rebase_dirs, fn dir ->
      case File.read(Path.join([git_dir, dir, "head-name"])) do
        {:ok, name} -> name |> String.trim() |> String.replace_prefix("refs/heads/", "")
        {:error, _reason} -> nil
      end
    end)
  end

  defp branch(nil, "HEAD"), do: nil
  defp branch(nil, abbrev), do: abbrev
  defp branch(stopped, _abbrev), do: stopped
end
