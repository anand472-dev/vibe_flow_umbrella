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

  defp refuse, do: {:error, {:not_available, @message}}
end
