defmodule Vf.Flow.Integrate do
  @moduledoc """
  `vf integrate` (C11, design/vf_interface §9.7). It asks the forge for the review request of the
  topic branch that is checked out, into the branch the topic type integrates into, and it reads the
  request's approval.

  This build runs the integration sequence up to the changelog:

    1. preflight: no argument, a topic branch of the flow checked out, the transport of `integrate`
       is `api` (`forge.transport.integrate`, through `Vf.Forge.Access`), and the forge of `origin`
       has a registered adapter (`Vf.Forge.GitHub`) that opens with its token.
    2. the gate: a passing attestation for HEAD in the ledger (`refs/notes/vibeflow`, C07, D-gate-commit).
       The quality gate command (C08) is not built, so the attestation is the record the gate leaves.
    3. the review request: the open request of the topic into its target, or a new one (`create_pr/4`).
    4. the approval: `pr_state/2`. A request that is not approved exits 1 and says so.
    5. to 6. the local integration and the cleanup, for an approved request (`Vf.Flow.Integrate.Local`):
       the topic is fast-forwarded into its target, the target is pushed to `origin`, and the topic's
       remote and local branches, its worktree and its keys are removed.

  The changelog and the bump record (step 7) are not built in this build. The forge never merges
  (D-integrate-local).
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Config
  alias Vf.Flow.{FlowConfig, FlowError, Store, TopicType}
  alias Vf.Flow.Integrate.Local
  alias Vf.Forge
  alias Vf.Forge.{Access, GitHub, Registry, Wrapper}
  alias Vf.Ledger
  alias Vf.Pipeline.{Cx, Repo}

  @default_token_env "VF_FORGE_TOKEN"

  @impl true
  def name, do: "integrate"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :integrate

  @impl true
  def preflight(%Cx{argv: argv, repo: %Repo{} = repo, policy: policy} = cx) do
    with :ok <- no_arguments(argv),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, _topic} <- topic(repo, cfg),
         {:ok, _handle} <- open_forge(repo, policy),
         do: {:ok, cx}
  end

  @impl true
  def act(%Cx{argv: argv, repo: %Repo{} = repo, policy: policy} = cx) do
    with :ok <- no_arguments(argv),
         {:ok, cfg} <- FlowConfig.load_initialized(repo),
         {:ok, topic} <- topic(repo, cfg),
         {:ok, head} <- Store.head_commit(repo),
         :ok <- gate(repo, head),
         {:ok, request, pr_state} <- review(repo, policy, topic) do
      outcome(cx, repo, topic, head, request, pr_state)
    end
  end

  defp outcome(cx, repo, topic, head, _request, :approved), do: Local.run(cx, repo, topic, head)

  defp outcome(cx, _repo, topic, _head, request, pr_state),
    do: verdict(cx, topic, request, pr_state)

  defp no_arguments([_name]), do: :ok
  defp no_arguments(_argv), do: {:error, FlowError.usage("integrate takes no arguments")}

  # The topic is the branch that HEAD names. Its type's parent is the branch it integrates into.
  defp topic(repo, cfg) do
    case Repo.branch(repo) do
      nil ->
        {:error,
         FlowError.refused(
           "HEAD is detached or names no commit: check out the topic branch to integrate"
         )}

      branch ->
        case TopicType.for_branch(cfg.types, branch) do
          nil -> {:error, FlowError.refused("#{branch} is not a topic branch of the flow")}
          %TopicType{parent: target} -> {:ok, %{branch: branch, target: target}}
        end
    end
  end

  defp gate(repo, head) do
    ledger = %Ledger{root: repo.root, backend: repo.backend, env: repo.handle.env}

    case Ledger.read(ledger, head) do
      {:ok, attestations} ->
        if Enum.any?(attestations, &passed?/1),
          do: :ok,
          else: {:error, FlowError.refused("the quality gate has not passed on #{head}")}

      {:error, reason} ->
        {:error, FlowError.failed("could not read the attestations of #{head}", reason)}
    end
  end

  defp passed?(%{gates: %{result: :pass}}), do: true
  defp passed?(_attestation), do: false

  # The review calls run only on the api transport. The cli transport is not built, and the wrapper
  # refuses every call that is not git-level (Vf.Forge.Access).
  defp open_forge(repo, policy) do
    Access.divert("integrate", &Config.forge_transport(policy, &1), :create_pr, %{
      api: fn -> forge_handle(repo, policy) end
    })
  end

  defp review(repo, policy, topic) do
    Access.divert("integrate", &Config.forge_transport(policy, &1), :create_pr, %{
      api: fn -> open_review(repo, policy, topic) end
    })
  end

  defp open_review(repo, policy, topic) do
    with {:ok, {adapter, state}} <- forge_handle(repo, policy),
         {:ok, request} <- adapter.create_pr(state, topic.branch, topic.target, title(topic)),
         {:ok, pr_state} <- adapter.pr_state(state, request) do
      {:ok, request, pr_state}
    end
  end

  defp forge_handle(repo, policy) do
    state = %{path: repo.root, remote: "origin", hint: hint(policy), env: repo.handle.env}
    token_env = token_env(policy)

    with {:ok, url} <- Wrapper.remote_url(state) do
      Registry.open(registry(policy), url, :api, System.get_env(token_env), token_env: token_env)
    end
  end

  defp registry(policy) do
    Registry.with_defaults()
    |> Registry.register(GitHub)
    |> Registry.put_hint(hint(policy))
  end

  # The policy's `forge.flavour` is validated at load, so it always names a flavour.
  defp hint(policy) do
    case Config.value(policy, "forge.flavour") do
      {:str, name} ->
        {:ok, flavour} = Forge.flavour_from_name(name)
        flavour

      nil ->
        nil
    end
  end

  defp token_env(policy) do
    case Config.value(policy, "forge.token_env") do
      {:str, name} -> name
      nil -> @default_token_env
    end
  end

  defp title(topic), do: "vf integrate #{topic.branch}"

  @doc """
  Returns the result of the action for a review request that is not approved: a closed one is refused,
  and any other state waits for the forge (exit 1, blocked). An approved request is integrated by
  `Vf.Flow.Integrate.Local`, not here. This is a pure function of its arguments.
  """
  @spec verdict(
          Cx.t(),
          %{branch: String.t(), target: String.t()},
          Forge.pr_ref(),
          Forge.pr_state()
        ) ::
          {:ok, Vf.Pipeline.Action.act_outcome(), Cx.t()} | {:error, {atom(), String.t()}}
  def verdict(_cx, _topic, request, :closed) do
    {:error, {:refused, "review request #{request.id} is closed: open a new one on the forge"}}
  end

  def verdict(cx, topic, request, pr_state) do
    text =
      "review request #{request.id} for #{topic.branch} into #{topic.target} is #{describe(pr_state)}: " <>
        "approve it on the forge, then run vf integrate again\n"

    {:ok, {:blocked, "review-pending"}, Cx.say(cx, text)}
  end

  defp describe(:open), do: "open"
  defp describe(:changes_requested), do: "changes requested"
end
