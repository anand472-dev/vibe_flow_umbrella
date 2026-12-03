defmodule Vf.Ledger.TestRepo do
  @moduledoc """
  Repository helpers for the ledger tests. Each repository is a copy of the shared template
  (`Vf.TestRepo`), and every commit, branch and checkout goes through `Vf.Git.Wrapper`. Only the
  template's own build runs git directly.
  """

  alias Vf.Git.{Backend, Wrapper}

  @doc "Makes `dir` a copy of the template, and returns its HEAD."
  @spec init(Path.t()) :: String.t()
  def init(dir) do
    File.rm_rf!(dir)
    Vf.TestRepo.copy(dir)
    head(dir)
  end

  @doc "Writes `content` to `name`, stages it and commits it, and returns the commit."
  @spec commit_file(Path.t(), String.t(), String.t(), String.t()) :: String.t()
  def commit_file(dir, name, content, message) do
    File.write!(Path.join(dir, name), content)
    :ok = Wrapper.add(handle(dir), [name])
    commit!(dir, message, false)
  end

  @doc "Makes an empty commit, and returns it."
  @spec empty_commit(Path.t(), String.t()) :: String.t()
  def empty_commit(dir, message), do: commit!(dir, message, true)

  @doc "Detaches HEAD at `commit`."
  @spec detach(Path.t(), String.t()) :: :ok
  def detach(dir, commit), do: Wrapper.detach(handle(dir), commit)

  @doc "Cherry-picks `commit` onto HEAD, and returns the new HEAD."
  @spec cherry_pick(Path.t(), String.t()) :: String.t()
  def cherry_pick(dir, commit) do
    {:ok, sha} = Wrapper.cherry_pick(handle(dir), commit)
    sha
  end

  @doc "Returns the commit that HEAD names."
  @spec head(Path.t()) :: String.t()
  def head(dir) do
    {:ok, sha} = Wrapper.ref_tip(handle(dir), "HEAD")
    sha
  end

  defp commit!(dir, message, allow_empty) do
    {:ok, sha} = Wrapper.commit(handle(dir), message, allow_empty)
    sha
  end

  defp handle(dir), do: Backend.handle(dir)
end
