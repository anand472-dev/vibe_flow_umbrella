defmodule Vf.Git.Wrapper do
  @moduledoc """
  The working git backend (design vf_interface §4, ADR-E17). It answers the
  `Vf.Git.Backend` callbacks with the vendored git wrapper (`Git`). Every git process
  runs through `Vf.Git.Runner` and then `Vf.Exec`.

  Every callback is answered by the vendored library, or by a raw git call through
  `Vf.Git.Raw` where the library has no function. A callback that cannot run returns an
  error and never falls back to another implementation (R2).

  A ref transaction is written to `git update-ref --stdin`. `Vf.Exec` refuses stdin, so the
  script runs in `/bin/sh` with the text in an environment variable.

  `show_file/3` returns the text trimmed of surrounding whitespace, because the vendored
  wrapper trims the output of `cat-file -p`.

  The planned callbacks, from `config_get/2` to `run/2`, return `Vf.Git.Error.t()` errors
  (see `Vf.Git.Errors`). `config_get/2` reads the effective config: the local value when there is
  one, then the global one, as git itself reads it. `config_set/3` and `config_list/2` use the
  local config.
  """

  @behaviour Vf.Git.Backend
  alias Vf.Git.GitDirs

  alias Git.Commands.{Log, Reflog}
  alias Vf.Git.{CommitInfo, Errors, GitDirs, Parse, Raw}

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

    with {:ok, %{git_dir: raw_git_dir, common_dir: raw_common_dir}} <- GitDirs.read(cfg),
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
    env = [{"VF_TX", Enum.join(ops, "\n") <> "\n"}, {"VF_MESSAGE", message}] ++ Raw.path_env(handle)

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
    env = [{"VF_COMMIT", commit}] ++ Raw.path_env(handle)

    with {:ok, _sha} <- ref_tip(handle, commit),
         {:ok, {output, code}} <- Vf.Exec.run("/bin/sh", ["-c", @patch_id_script], cd: handle.path, env: env, timeout: @timeout) do
      if code == 0, do: {:ok, first_id(output)}, else: {:error, {:failed, code, output}}
    end
  end

  @impl true
  def init(handle, branch) do
    with :ok <- File.mkdir_p(handle.path), do: git_done(handle, ["init", "-q", "--initial-branch", branch])
  end

  @impl true
  def clone(handle, url, dest) do
    with :ok <- git_done(handle, ["clone", "-q", "--", url, dest]), do: {:ok, dest}
  end

  @impl true
  def switch(handle, branch), do: git_done(handle, ["switch", "-q", branch])

  @impl true
  def add(handle, paths), do: git_done(handle, ["add", "--" | paths])

  @impl true
  def unstage(handle, paths), do: git_done(handle, ["reset", "-q", "--" | paths])

  @impl true
  def commit(handle, message, allow_empty) do
    empty = if allow_empty, do: ["--allow-empty"], else: []
    git_then_head(handle, ["commit", "-q", "-m", message] ++ empty)
  end

  @impl true
  def detach(handle, commit), do: git_done(handle, ["checkout", "-q", "--detach", commit])

  @impl true
  def cherry_pick(handle, commit) do
    case git_done(handle, ["cherry-pick", commit]) do
      :ok ->
        ref_tip(handle, "HEAD")

      {:error, _reason} = error ->
        # A conflict leaves the pick in progress. Abort it, so the repository is as it was.
        _aborted = run(handle, ["cherry-pick", "--abort"])
        error
    end
  end

  @impl true
  def config_get(handle, key) do
    # No scope flag: git reads the local value, then the global one, as it does for any command.
    case Git.git_config(get: key, config: config(handle)) do
      # git exits 1 with no output when the key is not set.
      {:error, {"", 1}} -> {:ok, nil}
      result -> tag_error(result)
    end
  end

  @impl true
  def config_set(handle, key, value) do
    case Git.git_config(set_key: key, set_value: value, local: true, config: config(handle)) do
      {:ok, :done} -> :ok
      result -> tag_error(result)
    end
  end

  @impl true
  def refs(handle, pattern) do
    # A literal tab separates the two fields. A ref name cannot hold one.
    format = "%(refname)\t%(objectname)"

    case Git.for_each_ref(pattern: pattern, format: format, config: config(handle)) do
      {:ok, output} -> {:ok, Enum.map(String.split(output, "\n", trim: true), &Parse.ref_info/1)}
      result -> tag_error(result)
    end
  end

  @impl true
  def reflog(handle, reference, since) do
    # The vendored command builds the format and reads the entries. It has no `--since`, so
    # the flag goes in front of its arguments.
    ["reflog" | rest] = Reflog.args(%Reflog{ref: reference})

    with {:ok, entries} <-
           handle
           |> Raw.capture(["reflog" | since_args(since)] ++ rest)
           |> parsed(&Reflog.parse_output/2) do
      {:ok, Enum.map(entries, &Parse.reflog_entry/1)}
    end
  end

  @impl true
  def log_range(_handle, [], _exclude), do: {:ok, []}

  def log_range(handle, include, exclude) do
    # Without a revision, `git log` lists HEAD, so an empty include list is answered above.
    revs = include ++ Enum.map(exclude, &"^#{&1}")
    args = Log.args(%Log{}) ++ revs ++ ["--"]

    with {:ok, commits} <- handle |> Raw.capture(args) |> parsed(&Log.parse_output/2) do
      {:ok, Enum.map(commits, fn commit -> %CommitInfo{oid: commit.hash, subject: commit.subject} end)}
    end
  end

  @impl true
  def numstat(handle, range) do
    # The vendored diff command has no `-z`, and it cannot turn off rename detection. So the
    # diff runs here, with `--no-renames` (a rename is a delete and an add) and `-z` (paths
    # are not quoted).
    handle
    |> Raw.capture(["diff", "--numstat", "--no-renames", "-z", range, "--"])
    |> parsed(&numstat_rows/2)
  end

  @impl true
  def is_ancestor(handle, ancestor, descendant) do
    tag_error(Git.merge_base(commits: [ancestor, descendant], is_ancestor: true, config: config(handle)))
  end

  @impl true
  def worktrees(handle) do
    case Git.worktree(config: config(handle)) do
      {:ok, entries} -> {:ok, Enum.map(entries, & &1.path)}
      result -> tag_error(result)
    end
  end

  @impl true
  def commit_index(handle, parent, message) do
    with {:ok, tree} <- index_tree(handle) do
      Git.commit_tree(tree: tree, parents: List.wrap(parent), message: message, config: config(handle))
      |> tag_error()
    end
  end

  @impl true
  def commit_index_signed(handle, parent, message, flags) do
    # LC_ALL=C keeps git's signing messages in English, which is how Vf.Sign reads a signer failure.
    with {:ok, tree} <- index_tree(handle),
         {:ok, stdout} <-
           git_stdout(
             handle,
             ["commit-tree"] ++ parent_args(parent) ++ flags ++ ["-m", message, tree],
             [{"LC_ALL", "C"}]
           ) do
      {:ok, String.trim(stdout)}
    end
  end

  @impl true
  def commit_signature(handle, commit) do
    # `--no-show-signature` stops `log.showSignature` from printing the verification before the letter.
    # ref_tip/2 returns git's own error tuple, so it is tagged here.
    with {:ok, oid} <- tag_error(ref_tip(handle, commit)),
         {:ok, stdout} <-
           git_stdout(handle, ["log", "-1", "--no-show-signature", "--format=%G?", oid, "--"]) do
      {:ok, String.trim(stdout)}
    end
  end

  @impl true
  def index_tree(handle), do: tag_error(Git.write_tree(config: config(handle)))

  @impl true
  def worktree_tree(handle, scratch) do
    scratch = Path.expand(scratch)
    scratch_config = config(handle, [{"GIT_INDEX_FILE", scratch}])

    with {:ok, dirs} <- tag_error(GitDirs.read(config(handle))),
         :ok <- seed_index(Path.join(Path.expand(dirs.git_dir, handle.path), "index"), scratch),
         {:ok, :done} <- tag_error(Git.add(all: true, config: scratch_config)) do
      tag_error(Git.write_tree(config: scratch_config))
    end
  end

  @impl true
  def run(handle, args), do: tag_error(Raw.run(handle, args))

  @impl true
  def fetch(handle, remote), do: git_done(handle, ["fetch", "--quiet", remote])

  @impl true
  def rebase_start(handle, upstream), do: rebase_step(handle, ["rebase", "--quiet", upstream])

  @impl true
  def rebase_continue(handle), do: rebase_step(handle, ["rebase", "--continue"])

  @impl true
  def rebase_abort(handle), do: git_done(handle, ["rebase", "--abort"])

  @impl true
  def merge_ff(handle, upstream), do: git_done(handle, ["merge", "--ff-only", "--quiet", upstream])

  @impl true
  def tag_create(handle, tag, message), do: git_done(handle, ["tag", "-a", "-m", message, tag])

  # The git binary is found on the PATH of the handle's environment (DR-I4). Without a PATH in it,
  # the library finds git itself. When the PATH has no git, the name below does not exist, so the
  # call fails with a spawn error.
  defp config(%{path: path, env: env}, extra_env \\ []) do
    Git.Config.new([working_dir: path, runner: Vf.Git.Runner, timeout: @timeout, env: extra_env] ++ binary_option(env))
  end

  defp binary_option(%{"PATH" => path}), do: [binary: find_git(path)]
  defp binary_option(_env), do: []

  defp find_git(path) do
    case :os.find_executable(~c"git", String.to_charlist(path)) do
      false -> "/nonexistent/git"
      found -> List.to_string(found)
    end
  end

  defp first_id(output), do: output |> String.split() |> List.first()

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

  # Maps the error of a vendored call to `Vf.Git.Error.t()`. Other results pass through.
  defp tag_error({:error, reason}), do: {:error, Errors.from_git(reason)}
  defp tag_error(result), do: result

  # `run/2` returns a git call that exits non-zero as `{:ok, output}`, so the status is checked here.
  defp git_done(handle, args) do
    with {:ok, %{status: status, stdout: stdout, stderr: stderr}} <- run(handle, args) do
      if status == 0, do: :ok, else: {:error, Errors.from_git({stdout <> stderr, status})}
    end
  end

  # Runs git as `git_done/2` does, then returns the commit id of the new HEAD.
  defp git_then_head(handle, args) do
    with :ok <- git_done(handle, args), do: ref_tip(handle, "HEAD")
  end

  # A rebase runs with no editor. Exit 0 means it finished. A non-zero exit with a rebase in progress
  # means a conflict stopped it. Any other failure is git's error, and the branch did not move.
  defp rebase_step(handle, args) do
    with {:ok, %{status: status, stdout: stdout, stderr: stderr}} <-
           tag_error(Raw.run(handle, args, [{"GIT_EDITOR", "true"}])) do
      cond do
        status == 0 -> {:ok, :done}
        rebasing_in?(handle) -> {:ok, :stopped}
        true -> {:error, Errors.from_git({stdout <> stderr, status})}
      end
    end
  end

  defp rebasing_in?(handle), do: match?({:ok, %{rebasing?: true}}, head(handle))

  # The standard output of a git call that must succeed. A non-zero exit is `{:failed, code, output}`,
  # where the output holds both streams. `env` adds environment pairs to the process.
  defp git_stdout(handle, args, env \\ []) do
    with {:ok, %{status: status, stdout: stdout, stderr: stderr}} <-
           tag_error(Raw.run(handle, args, env)) do
      if status == 0, do: {:ok, stdout}, else: {:error, Errors.from_git({stdout <> stderr, status})}
    end
  end

  defp parent_args(nil), do: []
  defp parent_args(parent), do: ["-p", parent]

  # Parses the output of a raw git call with the vendored parser, which takes the output and the exit code.
  defp parsed({:ok, {output, code}}, parse), do: tag_error(parse.(output, code))
  defp parsed({:error, reason}, _parse), do: {:error, Errors.from_git(reason)}

  defp since_args(nil), do: []
  defp since_args(since), do: ["--since=#{since}"]

  defp numstat_rows(output, 0), do: {:ok, Parse.numstat_rows(output)}
  defp numstat_rows(output, code), do: {:error, {output, code}}

  # The scratch index starts as a copy of the real index. A repository with no index yet has
  # nothing staged, so the scratch index starts empty.
  defp seed_index(index, scratch) do
    if File.exists?(index) do
      case File.cp(index, scratch) do
        :ok -> :ok
        {:error, reason} -> {:error, {:spawn, "cannot copy the index: #{reason}"}}
      end
    else
      _removed = File.rm(scratch)
      :ok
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
