defmodule Vf.Forge.Fake do
  @moduledoc """
  An in-memory forge for the conformance cases FG-7 to FG-10. It implements the whole
  `Vf.Forge` behaviour, and it honours its capabilities: a call that needs a false
  capability returns `{:error, {:unsupported, _}}`. Its state is an Agent, so the handle
  it returns is the Agent's pid.
  """

  @behaviour Vf.Forge

  alias Vf.Forge.{Capabilities, ForgeRepo}

  @refspec "+refs/notes/vibeflow:refs/notes/vibeflow"

  @doc "Starts a fake forge. Each capability defaults to true, and `:releases`, `:assets` and `:protected_branches` set one to false."
  @spec start(keyword()) :: pid()
  def start(opts \\ []) do
    capabilities = %Capabilities{
      releases: Keyword.get(opts, :releases, true),
      assets: Keyword.get(opts, :assets, true),
      protected_branches: Keyword.get(opts, :protected_branches, true)
    }

    repo = %ForgeRepo{host: "forge.test", port: nil, owner: "owner", name: "name"}

    {:ok, pid} =
      Agent.start_link(fn ->
        %{capabilities: capabilities, repo: repo, releases: %{}, prs: %{}, merged: []}
      end)

    pid
  end

  @doc "Approves a review request. The forge's reviewers do this, not vf."
  @spec approve(pid(), term()) :: :ok
  def approve(pid, pr_id) do
    Agent.update(pid, &put_in(&1.prs[pr_id].state, :approved))
  end

  @doc "Returns the bytes of an asset, or nil when the release or the asset is absent."
  @spec asset(pid(), String.t(), String.t()) :: binary() | nil
  def asset(pid, tag, name) do
    Agent.get(pid, &get_in(&1.releases, [tag, :assets, name]))
  end

  @doc "Returns the branches the forge has merged. The forge never merges, so this stays empty."
  @spec merged(pid()) :: [term()]
  def merged(pid), do: Agent.get(pid, & &1.merged)

  @impl true
  def flavour(_pid), do: :github

  @impl true
  def repo(pid), do: Agent.get(pid, & &1.repo)

  @impl true
  def capabilities(pid), do: Agent.get(pid, & &1.capabilities)

  @impl true
  def notes_fetch_refspec(_pid), do: @refspec

  @impl true
  def release_exists(pid, tag) do
    with_capability(pid, :releases, fn state -> {:ok, Map.has_key?(state.releases, tag)} end)
  end

  @impl true
  def release_by_tag(pid, tag) do
    with_capability(pid, :releases, fn state ->
      case Map.fetch(state.releases, tag) do
        {:ok, release} -> {:ok, %{id: release.id, tag: tag}}
        :error -> {:error, {:usage, "no release for #{tag}"}}
      end
    end)
  end

  @impl true
  def create_release(pid, tag, notes) do
    with_capability(pid, :releases, fn state ->
      if Map.has_key?(state.releases, tag) do
        {:error, {:usage, "a release for #{tag} already exists"}, state}
      else
        release = %{id: "release-#{tag}", tag: tag, notes: notes, assets: %{}}
        {:ok, %{id: release.id, tag: tag}, put_in(state.releases[tag], release)}
      end
    end)
  end

  @impl true
  def upload_asset(pid, %{tag: tag}, name, bytes) do
    with_capability(pid, :assets, fn state ->
      if Map.has_key?(state.releases, tag) do
        content = Enum.into(bytes, "")
        {:ok, :ok, put_in(state.releases[tag].assets[name], content)}
      else
        {:error, {:usage, "no release for #{tag}"}, state}
      end
    end)
  end

  @impl true
  def protected_branches(pid) do
    with_capability(pid, :protected_branches, fn state -> {:ok, ["master"], state} end)
  end

  @impl true
  def create_pr(pid, source, target, _title) do
    Agent.get_and_update(pid, fn state ->
      id = map_size(state.prs) + 1
      pr = %{id: id, source: source, target: target, state: :open}
      {{:ok, %{id: id, source: source, target: target}}, put_in(state.prs[id], pr)}
    end)
  end

  @impl true
  def pr_state(pid, %{id: id}) do
    Agent.get(pid, fn state ->
      case Map.fetch(state.prs, id) do
        {:ok, pr} -> {:ok, pr.state}
        :error -> {:error, {:usage, "no review request #{id}"}}
      end
    end)
  end

  defp with_capability(pid, capability, fun) do
    Agent.get_and_update(pid, fn state ->
      if Map.fetch!(state.capabilities, capability) do
        run(fun, state)
      else
        {{:error, {:unsupported, "this forge does not support #{capability}"}}, state}
      end
    end)
  end

  defp run(fun, state) do
    case fun.(state) do
      {:ok, result, new_state} -> {{:ok, result}, new_state}
      {:error, reason, new_state} -> {{:error, reason}, new_state}
      {:error, reason} -> {{:error, reason}, state}
      {:ok, result} -> {{:ok, result}, state}
    end
  end
end
