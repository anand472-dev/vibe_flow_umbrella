defmodule Vf.Git.Wrapper do
  @moduledoc """
  The working git backend (design vf_interface §4, ADR-E17). It answers the
  `Vf.Git.Backend` callbacks with the vendored git wrapper (`Git`). Every git process
  runs through `Vf.Git.Runner` and then `Vf.Exec`.

  Callbacks that no build consumer uses yet return `{:error, {:not_available, message}}`:
  ref transactions, notes, and patch ids (vf_interface §4.4). They fail loudly and never
  fall back to another implementation (R2).

  `show_file/3` returns the text trimmed of surrounding whitespace, because the vendored
  wrapper trims the output of `cat-file -p`.
  """

  @behaviour Vf.Git.Backend

  @timeout 30_000
  @rebase_dirs ["rebase-merge", "rebase-apply"]

  @impl true
  def status(path), do: Git.status(config: config(path))

  @impl true
  def root(path), do: Git.rev_parse(show_toplevel: true, config: config(path))

  @impl true
  def head(path) do
    cfg = config(path)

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
  def ref_tip(path, ref), do: Git.rev_parse(verify: true, ref: ref <> "^{commit}", config: config(path))

  @impl true
  def config_list(path, pattern) do
    regex = Regex.compile!(pattern)

    with {:ok, entries} <- Git.git_config(list: true, local: true, config: config(path)) do
      {:ok, Enum.filter(entries, fn {name, _value} -> Regex.match?(regex, name) end)}
    end
  end

  @impl true
  def show_file(path, ref, file), do: Git.cat_file("#{ref}:#{file}", print: true, config: config(path))

  @impl true
  def ref_tx(_path), do: not_available("ref transactions")

  @impl true
  def notes_read(_path, _notes_ref, _commit), do: not_available("notes")

  @impl true
  def notes_list(_path, _notes_ref), do: not_available("notes")

  @impl true
  def patch_id(_path, _commit), do: not_available("patch ids")

  @impl true
  def notes_add(_path, _notes_ref, _commit, _text), do: not_available("notes")

  defp config(path), do: Git.Config.new(working_dir: path, runner: Vf.Git.Runner, timeout: @timeout)

  defp not_available(what), do: {:error, {:not_available, "#{what} are not built in this build"}}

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
