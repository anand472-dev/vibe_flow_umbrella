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
  @spec namespace_setting(module(), Path.t()) :: {:ok, String.t() | nil} | {:error, term()}
  def namespace_setting(backend, root) do
    with {:ok, entries} <- config(backend, root, "^vf\\.namespace$") do
      {:ok, last_value(entries, "vf.namespace")}
    end
  end

  @doc "Returns the `{key, value}` pairs of the local `vf.*` keys, except the namespace."
  @spec local_pairs(module(), Path.t()) :: {:ok, [{String.t(), String.t()}]} | {:error, term()}
  def local_pairs(backend, root) do
    with {:ok, entries} <- config(backend, root, "^vf\\.") do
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
  @spec repo_policy(module(), Path.t()) :: {:ok, nil | %{json: map()}} | {:error, term()}
  def repo_policy(backend, root) do
    with {:ok, head} <- head(backend, root),
         {:ok, base} <- tip_base(backend, root, head) do
      case base do
        nil -> Files.read_working(root)
        base -> read_tip(backend, root, base)
      end
    end
  end

  defp policy_name(name), do: name |> String.replace("-", "_")

  defp config(backend, root, pattern) do
    case backend.config_list(root, pattern) do
      {:ok, entries} -> {:ok, entries}
      {:error, reason} -> {:error, {:precondition, "git config could not be read: #{inspect(reason)}"}}
    end
  end

  defp head(backend, root) do
    case backend.head(root) do
      {:ok, head} -> {:ok, head}
      {:error, reason} -> {:error, {:precondition, "git state could not be read: #{inspect(reason)}"}}
    end
  end

  defp tip_base(backend, root, %{branch: branch, linked?: linked?, rebasing?: rebasing?}) do
    if is_binary(branch) and (linked? or rebasing?),
      do: base_of(backend, root, branch),
      else: {:ok, nil}
  end

  defp base_of(backend, root, branch) do
    with {:ok, entries} <- config(backend, root, "^gitflow\\.branch\\.") do
      {:ok, last_value(entries, "gitflow.branch.#{branch}.base")}
    end
  end

  defp read_tip(backend, root, base) do
    ref = "refs/heads/" <> base

    case backend.ref_tip(root, ref) do
      {:ok, _commit} -> read_tip_files(backend, root, ref)
      {:error, _reason} -> {:error, {:precondition, "base branch #{base} does not exist"}}
    end
  end

  defp read_tip_files(backend, root, ref) do
    texts =
      for name <- Files.candidates(),
          {:ok, text} <- [backend.show_file(root, ref, name)],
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
