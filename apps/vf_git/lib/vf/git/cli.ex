defmodule Vf.Git.CLI do
  @moduledoc """
  The `cli` git backend (vf_interface §4.2). It is a stub in this build: every callback
  refuses with `{:error, {:not_available, message}}`, and it never falls back to another
  backend (R2). `Vf.Git.Wrapper` is the working backend.
  """

  @behaviour Vf.Git.Backend

  @message "the cli git backend is not built in this build"

  @impl true
  def status(_handle), do: refuse()

  @impl true
  def root(_handle), do: refuse()

  @impl true
  def head(_handle), do: refuse()

  @impl true
  def ref_tip(_handle, _ref), do: refuse()

  @impl true
  def config_list(_handle, _pattern), do: refuse()

  @impl true
  def show_file(_handle, _ref, _file), do: refuse()

  @impl true
  def ref_tx(_handle), do: refuse()

  @impl true
  def ref_update(_tx, _reference, _new, _old), do: refuse()

  @impl true
  def ref_delete(_tx, _reference, _old), do: refuse()

  @impl true
  def ref_commit(_tx, _message), do: refuse()

  @impl true
  def notes_read(_handle, _notes_ref, _commit), do: refuse()

  @impl true
  def notes_list(_handle, _notes_ref), do: refuse()

  @impl true
  def patch_id(_handle, _commit), do: refuse()

  @impl true
  def notes_add(_handle, _notes_ref, _commit, _text), do: refuse()

  @impl true
  def init(_handle, _branch), do: refuse()

  @impl true
  def clone(_handle, _url, _dest), do: refuse()

  @impl true
  def switch(_handle, _branch), do: refuse()

  @impl true
  def add(_handle, _paths), do: refuse()

  @impl true
  def unstage(_handle, _paths), do: refuse()

  @impl true
  def commit(_handle, _message, _allow_empty), do: refuse()

  @impl true
  def detach(_handle, _commit), do: refuse()

  @impl true
  def cherry_pick(_handle, _commit), do: refuse()

  @impl true
  def config_get(_handle, _key), do: refuse()

  @impl true
  def config_set(_handle, _key, _value), do: refuse()

  @impl true
  def refs(_handle, _pattern), do: refuse()

  @impl true
  def reflog(_handle, _reference, _since), do: refuse()

  @impl true
  def log_range(_handle, _include, _exclude), do: refuse()

  @impl true
  def numstat(_handle, _range), do: refuse()

  @impl true
  def is_ancestor(_handle, _ancestor, _descendant), do: refuse()

  @impl true
  def worktrees(_handle), do: refuse()

  @impl true
  def commit_index(_handle, _parent, _message), do: refuse()

  @impl true
  def commit_index_signed(_handle, _parent, _message, _flags), do: refuse()

  @impl true
  def commit_signature(_handle, _commit), do: refuse()

  @impl true
  def index_tree(_handle), do: refuse()

  @impl true
  def worktree_tree(_handle, _scratch), do: refuse()

  @impl true
  def run(_handle, _args), do: refuse()

  @impl true
  def fetch(_handle, _remote), do: refuse()

  @impl true
  def rebase_start(_handle, _upstream), do: refuse()

  @impl true
  def rebase_continue(_handle), do: refuse()

  @impl true
  def rebase_abort(_handle), do: refuse()

  @impl true
  def merge_ff(_handle, _upstream), do: refuse()

  @impl true
  def tag_create(_handle, _tag, _message), do: refuse()

  defp refuse, do: {:error, {:not_available, @message}}
end
