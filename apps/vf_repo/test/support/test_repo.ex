defmodule Vf.Forge.TestRepo do
  alias Vf.TestRepo.Tmp
  @moduledoc """
  Temporary git repositories for the wrapper tests. Each one is removed when its test exits.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Creates a repository, with the remote `origin` set to `url` when one is given."
  @spec new(String.t() | nil) :: Path.t()
  def new(origin \\ nil) do
    root = Tmp.dir("vf_repo_")
    on_exit(fn -> File.rm_rf!(root) end)
    File.mkdir_p!(root)
    git!(root, ["init", "-q", "-b", "master"])

    if origin, do: git!(root, ["config", "remote.origin.url", origin])
    root
  end

  @doc "Sets a remote's URL in a repository."
  @spec set_remote!(Path.t(), String.t(), String.t()) :: :ok
  def set_remote!(root, name, url) do
    git!(root, ["config", "remote.#{name}.url", url])
    :ok
  end

  @doc "Runs git in a repository and returns its output. Raises when git fails."
  @spec git!(Path.t(), [String.t()]) :: String.t()
  def git!(root, args) do
    case System.cmd("git", ["-C", root | args], stderr_to_stdout: true) do
      {out, 0} -> out
      {out, code} -> raise "git #{Enum.join(args, " ")} failed (#{code}): #{out}"
    end
  end
end
