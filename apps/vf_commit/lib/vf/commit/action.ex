defmodule Vf.Commit.Action do
  @moduledoc """
  `vf commit` as a pipeline action (`Vf.Pipeline.Action`, C19). It turns the staged changes into one
  recorded commit, in this order:

    1. Preflight: the arguments parse, HEAD names a branch, and something is staged. A refusal here
       records nothing.
    2. The gate: the quality layer's check and test recipes (`Vf.Quality.Test.act/1`). A blocked gate
       exits 1, before any agent is called.
    3. The message. `-m` is used as given, and no agent is called. Otherwise the configured agent
       drafts it, after consent is given, and the person reviews it, unless `-y` skips the review.
    4. The write (`Vf.Commit.Write`): the commit, its attestation note and the branch move, together.
       A branch that moved during the commit exits 3, and nothing is recorded.
    5. The `commit` event, whose `message_source` is `human` or `agent:<name>`, as the message is (I4).

  Consent and review are asked through `confirm`, a function from a question to an answer. A run with no
  terminal gets one that always says no (`Vf.Commit.Confirm`). The agent keys are honoured only from the
  user and local layers, so a repository cannot turn on the agent or its consent (I3).
  """

  @behaviour Vf.Pipeline.Action

  alias Vf.Commit.Agent.Exec
  alias Vf.Commit.{Argv, Confirm, Diff, Message, Write}
  alias Vf.Config
  alias Vf.Config.Policy
  alias Vf.Pipeline.{Cx, Emit}
  alias Vf.Quality.Test, as: QualityTest

  @agent_key "commit.message.agent"
  @consent_key "commit.message.assume_consent"
  @review_refused "the message was not confirmed: nothing was committed; pass -y to commit an agent message without the review"

  defstruct message: nil, yes: false, agent: nil, runner: nil, confirm: nil

  @type t :: %__MODULE__{
          message: String.t() | nil,
          yes: boolean(),
          agent: {module(), term()} | nil,
          runner: {module(), term()} | nil,
          confirm: (String.t() -> boolean()) | nil
        }

  @impl true
  def name, do: "commit"

  @impl true
  def needs, do: :repo

  @impl true
  def mutation, do: :commit

  @impl true
  def preflight(%Cx{} = cx) do
    with {:ok, _options} <- Argv.parse(cx.argv),
         {:ok, _branch} <- branch(cx.repo),
         {:ok, _diff} <- staged(cx.repo) do
      {:ok, cx}
    end
  end

  @impl true
  def act(%Cx{} = cx) do
    with {:ok, %{message: message, yes: yes}} <- Argv.parse(cx.argv),
         {:ok, agent} <- agent(message, cx.policy) do
      action = %__MODULE__{
        message: message,
        yes: yes,
        agent: agent,
        runner: {Exec, %Exec{}},
        confirm: Confirm.terminal()
      }

      run(action, cx)
    end
  end

  @doc """
  Runs the flow of `action` in `cx` (steps 2 to 5 above, after the preflight). It returns what
  `act/1` returns: `{:ok, outcome, cx}`, or `{:error, {tag, words}}` for a refusal.
  """
  @spec run(t(), Cx.t()) ::
          {:ok, Vf.Pipeline.Action.act_outcome(), Cx.t()} | {:error, Vf.Pipeline.Action.error()}
  def run(%__MODULE__{} = action, %Cx{} = cx) do
    with {:ok, branch} <- branch(cx.repo),
         {:ok, diff} <- staged(cx.repo) do
      case QualityTest.act(cx) do
        {:ok, :pass, cx} -> message_and_commit(action, cx, branch, diff)
        {:ok, {:blocked, rule}, cx} -> {:ok, {:blocked, rule}, cx}
        {:error, error} -> {:error, error}
      end
    end
  end

  @doc """
  Whether a value of an agent key may be honoured, given the layer it came from (C03, I3). Only the
  user and local layers may turn on an agent or its consent. A repository's own value is ignored.
  """
  @spec agent_key_allowed(Policy.source()) :: boolean()
  def agent_key_allowed(source), do: source in [:user, :local]

  defp message_and_commit(action, cx, branch, diff) do
    with {:ok, message, source} <- obtain(action, cx, diff) do
      commit(cx, branch, message, source, diff)
    end
  end

  defp obtain(%__MODULE__{message: message}, _cx, _diff) when is_binary(message),
    do: {:ok, message, "human"}

  defp obtain(%__MODULE__{agent: nil}, _cx, _diff),
    do: {:error, {:usage, "no message: pass -m or set commit.message.agent"}}

  defp obtain(%__MODULE__{agent: {module, _state}} = action, cx, diff) do
    with :ok <- consent(action, cx.policy, module, diff),
         {:ok, message} <- Message.draft(module, action.runner, cx.policy, diff),
         :ok <- review(action, message) do
      {:ok, message, "agent:" <> module.name()}
    end
  end

  defp consent(action, policy, module, diff) do
    cond do
      assume_consent?(policy) ->
        :ok

      action.confirm.(Message.consent_question(module.name(), diff)) ->
        :ok

      true ->
        {:error,
         {:refused, "no consent to send the diff to the #{module.name()} agent: nothing was sent"}}
    end
  end

  defp review(%__MODULE__{yes: true}, _message), do: :ok

  defp review(%__MODULE__{confirm: confirm}, message) do
    if confirm.(Message.review_question(message)),
      do: :ok,
      else: {:error, {:refused, @review_refused}}
  end

  defp commit(cx, branch, message, source, diff) do
    case Write.land(cx, branch, message) do
      {:ok, landed} ->
        cx = Emit.emit(cx, :commit, commit_event(landed, source, diff))
        {:ok, :pass, Cx.say(cx, "[#{branch} #{short(landed.sha)}] #{subject(message)}\n")}

      {:moved, landed} ->
        {:ok, :stopped, Cx.say(cx, moved_text(branch, landed))}

      {:error, words} ->
        {:error, {:refused, words}}
    end
  end

  defp commit_event(landed, source, diff) do
    %{
      sha: landed.sha,
      parent: landed.parent,
      result: :pass,
      added: diff.added,
      deleted: diff.deleted,
      files: length(diff.files),
      message_source: source,
      attested: true
    }
  end

  defp moved_text(branch, landed) do
    "vf commit: #{branch} moved during the commit, so nothing was recorded and the index is unchanged. " <>
      "The commit #{short(landed.sha)} was written but is not on the branch. Run vf commit again.\n"
  end

  defp short(sha), do: String.slice(sha, 0, 7)

  defp subject(message), do: message |> String.split("\n", parts: 2) |> hd()

  defp branch(%{backend: backend, handle: handle}) do
    case backend.head(handle) do
      {:ok, %{branch: nil}} ->
        {:error, {:refused, "HEAD is detached: check out a branch to commit"}}

      {:ok, %{branch: branch}} ->
        {:ok, branch}

      {:error, reason} ->
        {:error, {:refused, "could not read HEAD: #{Diff.describe(reason)}"}}
    end
  end

  defp staged(repo) do
    case Diff.staged(repo) do
      {:ok, diff} ->
        if Diff.empty?(diff), do: {:error, {:usage, "nothing staged"}}, else: {:ok, diff}

      {:error, words} ->
        {:error, {:refused, "could not read the staged changes: #{words}"}}
    end
  end

  # The agent of the policy, as an adapter. A name with no adapter is refused only when a message is
  # needed from it: with `-m` it is never called, so it is not a refusal.
  defp agent(message, policy) do
    case configured(policy) do
      nil ->
        {:ok, nil}

      name ->
        case Message.adapter(name) do
          {:ok, module} ->
            {:ok, {module, nil}}

          :error when message == nil ->
            {:error, {:refused, "commit-message agent #{name} has no adapter in this build"}}

          :error ->
            {:ok, nil}
        end
    end
  end

  defp configured(policy) do
    case Config.value(policy, @agent_key) do
      {:str, name} -> if agent_key_allowed(Config.source_of(policy, @agent_key)), do: name
      _unset -> nil
    end
  end

  defp assume_consent?(policy) do
    Config.value(policy, @consent_key) == {:bool, true} and
      agent_key_allowed(Config.source_of(policy, @consent_key))
  end
end
