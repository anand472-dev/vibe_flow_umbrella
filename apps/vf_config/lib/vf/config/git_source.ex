defmodule Vf.Config.GitSource do
  @moduledoc """
  Reads policy from git through a `Vf.Git.Backend` module (design §3, §7).

  It reads the namespace and the local `vf.*` keys from `.git/config`, and the
  repository policy file. In a linked worktree, or during a stopped rebase, when the
  branch has a `gitflow.branch.<branch>.base` key, the policy file is read from the
  tip of that base branch (the base-tip rule).

  Git names are lowercase and cannot hold an underscore, so a `-` in a `vf.*` name
  stands for `_` in a policy key: `vf.commit.max-lines` is `commit.max_lines`.
  """

  alias Vf.Config.Files

  @doc "Returns the namespace set in `.git/config` (`vf.namespace`), or `nil`."
  @spec namespace_setting(module(), Vf.Git.Backend.handle()) :: {:ok, String.t() | nil} | {:error, term()}
  def namespace_setting(backend, handle) do
    with {:ok, entries} <- config(backend, handle, "^vf\\.namespace$") do
      {:ok, last_value(entries, "vf.namespace")}
    end
  end

  @doc "Returns the `{key, value}` pairs of the local `vf.*` keys, except the namespace."
  @spec local_pairs(module(), Vf.Git.Backend.handle()) :: {:ok, [{String.t(), String.t()}]} | {:error, term()}
  def local_pairs(backend, handle) do
    with {:ok, entries} <- config(backend, handle, "^vf\\.") do
      pairs =
        for {"vf." <> name, value} <- entries,
            name != "namespace",
            do: {policy_name(name), value}

      {:ok, pairs}
    end
  end

  @doc """
  Returns the repository policy file: `nil` when there is none, or a map with its
  decoded `json`. The base-tip rule applies when the working copy is a linked
  worktree or a stopped rebase, and its branch has a base.
  """
  @spec repo_policy(module(), Vf.Git.Backend.handle()) :: {:ok, nil | %{json: map()}} | {:error, term()}
  def repo_policy(backend, handle) do
    with {:ok, head} <- head(backend, handle),
         {:ok, base} <- tip_base(backend, handle, head) do
      case base do
        nil -> Files.read_working(handle.path)
        base -> read_tip(backend, handle, base)
      end
    end
  end

  defp policy_name(name), do: name |> String.replace("-", "_")

  defp config(backend, handle, pattern) do
    case backend.config_list(handle, pattern) do
      {:ok, entries} -> {:ok, entries}
      {:error, reason} -> {:error, {:precondition, "git config could not be read: #{inspect(reason)}"}}
    end
  end

  defp head(backend, handle) do
    case backend.head(handle) do
      {:ok, head} -> {:ok, head}
      {:error, reason} -> {:error, {:precondition, "git state could not be read: #{inspect(reason)}"}}
    end
  end

  defp tip_base(backend, handle, %{branch: branch, linked?: linked?, rebasing?: rebasing?}) do
    if is_binary(branch) and (linked? or rebasing?),
      do: base_of(backend, handle, branch),
      else: {:ok, nil}
  end

  defp base_of(backend, handle, branch) do
    with {:ok, entries} <- config(backend, handle, "^gitflow\\.branch\\.") do
      {:ok, last_value(entries, "gitflow.branch.#{branch}.base")}
    end
  end

  defp read_tip(backend, handle, base) do
    ref = "refs/heads/" <> base

    case backend.ref_tip(handle, ref) do
      {:ok, _commit} -> read_tip_files(backend, handle, ref)
      {:error, _reason} -> {:error, {:precondition, "base branch #{base} does not exist"}}
    end
  end

  defp read_tip_files(backend, handle, ref) do
    texts =
      for name <- Files.candidates(),
          {:ok, text} <- [backend.show_file(handle, ref, name)],
          into: %{},
          do: {name, text}

    Files.policy_from_texts(texts, ref)
  end

  defp last_value(entries, name) do
    entries
    |> Enum.filter(fn {entry, _value} -> entry == name end)
    |> List.last()
    |> case do
      nil -> nil
      {_name, value} -> value
    end
  end
end
